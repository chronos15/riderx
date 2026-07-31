import {
  asaasConfig,
  asaasTransferState,
  createAsaasPixTransfer,
  findAsaasTransferByExternalReference,
  retrieveAsaasTransfer,
  isDefinitiveAsaasFailure,
  safeAsaasTransfer,
} from './asaas.ts';

type JsonMap = Record<string, any>;
const confirmationWindowMs = 2 * 60 * 1000;

function payoutReference(rideId: string, attempt: number) {
  return `asaas-driver-payout-${rideId}-attempt-${Math.max(1, attempt)}`;
}

function keyChanged(local: JsonMap, pixKey: string, pixKeyType: string) {
  return String(local.payout_pix_key_snapshot ?? '') !== pixKey ||
    String(local.payout_pix_key_type_snapshot ?? '').toUpperCase() !== pixKeyType;
}

function recentlyAttempted(local: JsonMap) {
  const attemptedAt = Date.parse(String(local.last_attempt_at ?? ''));
  return Number.isFinite(attemptedAt) && Date.now() - attemptedAt < confirmationWindowMs;
}

async function resetForCorrectedKey(
  admin: any,
  local: JsonMap,
  pixKey: string,
  pixKeyType: string,
) {
  const update = await admin.from('driver_transfers').update({
    provider_attempt: Number(local.provider_attempt ?? 1) + 1,
    asaas_transfer_id: null,
    status: 'pending',
    payout_pix_key_snapshot: pixKey,
    payout_pix_key_type_snapshot: pixKeyType,
    provider_receipt_url: null,
    provider_end_to_end_id: null,
    failure_code: null,
    failure_message: null,
    last_attempt_at: null,
    updated_at: new Date().toISOString(),
  }).eq('id', local.id).select('*').single();
  if (update.error) throw update.error;
  return update.data as JsonMap;
}

export async function ensureAsaasDriverPayout(admin: any, rideId: string) {
  const rideResult = await admin.from('rides')
    .select('id,ride_request_id,driver_id,status,payment_method,payment_timing,payment_channel,payment_status,final_price,platform_fee,driver_earning')
    .eq('id', rideId).single();
  if (rideResult.error) throw rideResult.error;
  const ride = rideResult.data as JsonMap;
  if (ride.status !== 'completed') return { required: false, reason: 'ride_not_completed' };
  if (ride.payment_channel !== 'online' || ride.payment_timing !== 'prepaid') {
    return { required: false, reason: 'physical_payment' };
  }
  if (ride.payment_status !== 'paid') {
    return { required: true, status: 'pending', reason: 'payment_not_approved' };
  }

  const settingsResult = await admin.from('platform_operation_settings')
    .select('asaas_pix_enabled,asaas_payout_enabled').eq('id', 1).single();
  if (settingsResult.error) throw settingsResult.error;
  const asaasEnabled = settingsResult.data.asaas_pix_enabled === true && settingsResult.data.asaas_payout_enabled === true;

  const txResult = await admin.from('payment_transactions')
    .select('*')
    .or(`ride_id.eq.${ride.id},ride_request_id.eq.${ride.ride_request_id}`)
    .eq('provider', 'asaas')
    .in('status', ['approved', 'partially_refunded'])
    .in('payment_purpose', ['ride_fare', 'route_adjustment'])
    .order('created_at', { ascending: true });
  if (txResult.error) throw txResult.error;
  const transactions = (txResult.data ?? []) as JsonMap[];
  if (!transactions.length) return { required: false, reason: 'not_asaas_payment' };
  const transaction = transactions[0];
  const netPaid = transactions.reduce(
    (sum, item) => sum + Math.max(0, Number(item.amount ?? 0) - Number(item.refunded_amount ?? 0)),
    0,
  );

  const paymentSettingsResult = await admin.from('driver_payment_settings')
    .select('*').eq('driver_id', ride.driver_id).maybeSingle();
  if (paymentSettingsResult.error) throw paymentSettingsResult.error;
  const payoutSettings = paymentSettingsResult.data as JsonMap | null;
  const pixKey = String(payoutSettings?.payout_pix_key ?? '').trim();
  const pixKeyType = String(payoutSettings?.payout_pix_key_type ?? '').trim().toUpperCase();
  const payoutReady = Boolean(
    asaasEnabled && payoutSettings?.payout_pix_enabled === true && pixKey &&
    ['CPF','CNPJ','EMAIL','PHONE','EVP'].includes(pixKeyType),
  );

  const grossAmount = Math.max(0, Number(ride.driver_earning ?? 0));
  if (grossAmount > netPaid + 0.01) {
    throw new Error('O repasse calculado excede o valor Pix Asaas confirmado para a corrida.');
  }
  const internalIdempotencyKey = `driver-payout-${ride.id}`;
  const existingResult = await admin.from('driver_transfers').select('*').eq('ride_id', ride.id).maybeSingle();
  if (existingResult.error) throw existingResult.error;
  let local = existingResult.data as JsonMap | null;

  if (local && local.provider !== 'asaas') {
    return { required: true, transfer: local, duplicate: true, reason: 'provider_already_locked' };
  }

  let debtRecovered = Number(local?.debt_recovered_amount ?? 0);
  let amount = Number(local?.amount ?? grossAmount);
  if (!local) {
    const recoveryResult = await admin.rpc('apply_driver_wallet_recovery_rpc', {
      p_ride_id: ride.id,
      p_gross_amount: grossAmount,
    });
    if (recoveryResult.error) throw recoveryResult.error;
    debtRecovered = Math.max(0, Number(recoveryResult.data?.debt_recovered_amount ?? 0));
    amount = Math.max(0, Number(recoveryResult.data?.net_amount ?? grossAmount));

    const inserted = await admin.from('driver_transfers').insert({
      ride_id: ride.id,
      ride_request_id: ride.ride_request_id,
      payment_transaction_id: transaction.id,
      driver_id: ride.driver_id,
      provider: 'asaas',
      provider_attempt: 1,
      transfer_group: `ride_${ride.ride_request_id || ride.id}`,
      idempotency_key: internalIdempotencyKey,
      gross_amount: grossAmount.toFixed(2),
      debt_recovered_amount: debtRecovered.toFixed(2),
      amount: amount.toFixed(2),
      currency: 'BRL',
      payout_pix_key_snapshot: pixKey || null,
      payout_pix_key_type_snapshot: pixKeyType || null,
      status: amount <= 0 ? 'wallet_settled' : payoutReady ? 'pending' : 'requires_onboarding',
      transferred_at: amount <= 0 ? new Date().toISOString() : null,
      failure_message: amount <= 0 ? null : payoutReady ? null : 'Cadastre e ative uma chave Pix de repasse no aplicativo.',
    }).select('*').single();
    if (inserted.error) {
      if (String(inserted.error.code ?? '') !== '23505') throw inserted.error;
      const concurrent = await admin.from('driver_transfers').select('*').eq('ride_id', ride.id).single();
      if (concurrent.error) throw concurrent.error;
      local = concurrent.data as JsonMap;
    } else local = inserted.data as JsonMap;
  }

  amount = Math.max(0, Number(local.amount ?? amount));
  if (['transferred','partially_reversed','reversed','wallet_settled'].includes(String(local.status))) {
    return { required: true, transfer: local, duplicate: true, wallet_recovery: debtRecovered };
  }

  // Sincroniza uma transferência já conhecida. Uma falha definitiva só recebe
  // nova tentativa quando o motorista corrigir a chave Pix.
  if (local.asaas_transfer_id) {
    const remote = await retrieveAsaasTransfer(String(local.asaas_transfer_id));
    const status = asaasTransferState(remote.status);
    const updated = await admin.from('driver_transfers').update({
      status,
      provider_receipt_url: remote.transactionReceiptUrl || local.provider_receipt_url || null,
      provider_end_to_end_id: remote.endToEndIdentifier || local.provider_end_to_end_id || null,
      failure_code: status === 'failed' ? 'asaas_transfer_failed' : null,
      failure_message: remote.failReason || null,
      transferred_at: status === 'transferred' ? (local.transferred_at || new Date().toISOString()) : local.transferred_at,
      raw_response: safeAsaasTransfer(remote),
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (updated.error) throw updated.error;
    local = updated.data as JsonMap;
    if (status !== 'failed' || !payoutReady || !keyChanged(local, pixKey, pixKeyType)) {
      return { required: true, transfer: local, synced: true };
    }
    local = await resetForCorrectedKey(admin, local, pixKey, pixKeyType);
  }

  if (String(local.status) === 'failed') {
    if (!payoutReady || !keyChanged(local, pixKey, pixKeyType)) {
      return {
        required: true,
        transfer: local,
        rejected: true,
        requires_key_correction: true,
      };
    }
    local = await resetForCorrectedKey(admin, local, pixKey, pixKeyType);
  }

  const attempt = Math.max(1, Number(local.provider_attempt ?? 1));
  const externalReference = payoutReference(ride.id, attempt);
  const recoveredTransfer = await findAsaasTransferByExternalReference(externalReference).catch(() => null);
  if (recoveredTransfer) {
    const status = asaasTransferState(recoveredTransfer.status);
    const updated = await admin.from('driver_transfers').update({
      asaas_transfer_id: recoveredTransfer.id,
      provider_external_reference: externalReference,
      status,
      provider_receipt_url: recoveredTransfer.transactionReceiptUrl || null,
      provider_end_to_end_id: recoveredTransfer.endToEndIdentifier || null,
      failure_code: status === 'failed' ? 'asaas_transfer_failed' : null,
      failure_message: recoveredTransfer.failReason || null,
      raw_response: safeAsaasTransfer(recoveredTransfer),
      transferred_at: status === 'transferred' ? (local.transferred_at || new Date().toISOString()) : local.transferred_at,
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (updated.error) throw updated.error;
    return { required: true, transfer: updated.data, recovered: true };
  }

  // Toda tentativa em estado incerto espera a janela de reconciliação, mesmo
  // se o processo caiu antes de gravar o código específico da falha.
  if (String(local.status) === 'processing' && recentlyAttempted(local)) {
    return { required: true, transfer: local, confirmation_required: true };
  }
  if (amount <= 0) return { required: true, transfer: local, wallet_settled: true };
  if (!payoutReady || !asaasConfig().ready) {
    const pending = await admin.from('driver_transfers').update({
      status: 'requires_onboarding',
      payout_pix_key_snapshot: pixKey || null,
      payout_pix_key_type_snapshot: pixKeyType || null,
      failure_message: !asaasEnabled
        ? 'Os repasses automáticos Asaas ainda não estão ativos.'
        : !asaasConfig().ready
          ? 'A credencial Asaas não está configurada no backend.'
          : 'Cadastre e ative uma chave Pix de repasse.',
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (pending.error) throw pending.error;
    return { required: true, transfer: pending.data, requires_onboarding: true };
  }

  const attemptedAt = new Date().toISOString();
  const processing = await admin.from('driver_transfers').update({
    status: 'processing',
    retry_count: Number(local.retry_count ?? 0) + 1,
    last_attempt_at: attemptedAt,
    payout_pix_key_snapshot: pixKey,
    payout_pix_key_type_snapshot: pixKeyType,
    failure_code: null,
    failure_message: null,
    provider_external_reference: externalReference,
    updated_at: attemptedAt,
  }).eq('id', local.id)
    .in('status', ['pending','requires_onboarding','processing'])
    .select('*').maybeSingle();
  if (processing.error) throw processing.error;
  if (!processing.data) {
    const current = await admin.from('driver_transfers').select('*').eq('id', local.id).single();
    if (current.error) throw current.error;
    return { required: true, transfer: current.data, concurrent: true };
  }
  local = processing.data as JsonMap;

  try {
    const transfer = await createAsaasPixTransfer({
      value: amount,
      pixKey,
      pixKeyType,
      description: `Repasse corrida Rider X ${ride.id}`,
      externalReference,
    });
    const status = asaasTransferState(transfer.status);
    const updated = await admin.from('driver_transfers').update({
      provider: 'asaas',
      asaas_transfer_id: transfer.id,
      provider_external_reference: externalReference,
      status,
      provider_receipt_url: transfer.transactionReceiptUrl || null,
      provider_end_to_end_id: transfer.endToEndIdentifier || null,
      raw_response: safeAsaasTransfer(transfer),
      transferred_at: status === 'transferred' ? new Date().toISOString() : null,
      failure_code: status === 'failed' ? 'asaas_transfer_failed' : null,
      failure_message: transfer.failReason || null,
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (updated.error) throw updated.error;
    return { required: true, transfer: updated.data, wallet_recovery: debtRecovered };
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    const definitive = isDefinitiveAsaasFailure(error);
    const failed = await admin.from('driver_transfers').update({
      status: definitive ? 'failed' : 'processing',
      failure_code: definitive ? 'asaas_transfer_rejected' : 'asaas_confirmation_required',
      failure_message: message.slice(0, 800),
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (failed.error) throw failed.error;
    return {
      required: true, transfer: failed.data,
      confirmation_required: !definitive, rejected: definitive, error: message,
    };
  }
}
