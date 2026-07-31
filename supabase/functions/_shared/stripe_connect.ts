import {
  stripeForm,
  stripeRequest,
  type StripeAccount,
  type StripeAccountLink,
  type StripeLoginLink,
  type StripeTransfer,
} from './stripe.ts';

type JsonMap = Record<string, any>;

function cleanDocument(value: unknown) {
  return String(value ?? '').replace(/\D/g, '');
}

function splitName(value: unknown) {
  const parts = String(value ?? '').trim().split(/\s+/).filter(Boolean);
  return {
    firstName: parts.shift() || 'Motorista',
    lastName: parts.join(' ') || 'Rider X',
  };
}

function destinationId(value: StripeTransfer['destination']) {
  if (typeof value === 'string') return value;
  return value?.id ? String(value.id) : null;
}

export function connectStatus(account: StripeAccount) {
  const cardPaymentsEnabled = account.capabilities?.card_payments === 'active';
  const transfersEnabled = account.capabilities?.transfers === 'active';
  const detailsSubmitted = account.details_submitted === true;
  const disabledReason = account.requirements?.disabled_reason ?? null;
  let status = 'pending';
  if (disabledReason) status = 'restricted';
  const requiresCardPayments = String(account.country ?? 'BR').toUpperCase() === 'BR';
  if (
    detailsSubmitted &&
    transfersEnabled &&
    (!requiresCardPayments || cardPaymentsEnabled) &&
    account.payouts_enabled
  ) status = 'enabled';
  if (disabledReason === 'rejected.fraud' || disabledReason === 'rejected.terms_of_service') {
    status = 'disabled';
  }
  return {
    status,
    detailsSubmitted,
    cardPaymentsEnabled,
    transfersEnabled,
    payoutsEnabled: account.payouts_enabled === true,
    chargesEnabled: account.charges_enabled === true,
    disabledReason,
    currentlyDue: account.requirements?.currently_due ?? [],
    pastDue: account.requirements?.past_due ?? [],
    eventuallyDue: account.requirements?.eventually_due ?? [],
    payoutSchedule: account.settings?.payouts?.schedule?.interval ?? null,
  };
}

export async function persistConnectAccount(
  admin: any,
  account: StripeAccount,
  driverId?: string | null,
  userId?: string | null,
) {
  const resolvedDriverId = driverId || account.metadata?.driver_id || null;
  const resolvedUserId = userId || account.metadata?.user_id || null;
  if (!resolvedDriverId || !resolvedUserId) {
    throw new Error('A conta Stripe não possui vínculo com o motorista Rider X.');
  }
  const state = connectStatus(account);
  const result = await admin.from('driver_connect_accounts').upsert({
    driver_id: resolvedDriverId,
    user_id: resolvedUserId,
    provider: 'stripe',
    stripe_account_id: account.id,
    country: account.country ?? 'BR',
    account_type: account.controller?.stripe_dashboard?.type ?? account.type ?? 'express',
    onboarding_status: state.status,
    details_submitted: state.detailsSubmitted,
    transfers_enabled: state.transfersEnabled,
    payouts_enabled: state.payoutsEnabled,
    charges_enabled: state.chargesEnabled,
    requirements_currently_due: state.currentlyDue,
    requirements_past_due: state.pastDue,
    requirements_eventually_due: state.eventuallyDue,
    disabled_reason: state.disabledReason,
    payout_schedule: state.payoutSchedule,
    last_synced_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  }, { onConflict: 'driver_id' }).select('*').single();
  if (result.error) throw result.error;
  return result.data as JsonMap;
}

export async function retrieveAndPersistConnectAccount(
  admin: any,
  stripeAccountId: string,
  driverId?: string | null,
  userId?: string | null,
) {
  let account = await stripeRequest<StripeAccount>(
    `/v1/accounts/${encodeURIComponent(stripeAccountId)}`,
  );

  // No Brasil, a Stripe exige que card_payments e transfers sejam
  // solicitadas em conjunto, mesmo quando a conta conectada será usada
  // apenas como destinatária de separate charges and transfers.
  const country = String(account.country ?? 'BR').toUpperCase();
  const requestedStatuses = new Set(['active', 'inactive', 'pending']);
  const cardPaymentsRequested = requestedStatuses.has(
    String(account.capabilities?.card_payments ?? ''),
  );
  const transfersRequested = requestedStatuses.has(
    String(account.capabilities?.transfers ?? ''),
  );

  if (country === 'BR' && (!cardPaymentsRequested || !transfersRequested)) {
    const capabilityForm = stripeForm({
      'capabilities[card_payments][requested]': true,
      'capabilities[transfers][requested]': true,
    });
    account = await stripeRequest<StripeAccount>(
      `/v1/accounts/${encodeURIComponent(stripeAccountId)}`,
      { method: 'POST', body: capabilityForm },
      `connect-capabilities-br-${stripeAccountId}-10-21`,
    );
  }

  const local = await persistConnectAccount(admin, account, driverId, userId);
  return { account, local };
}

export async function ensureDriverConnectAccount(
  admin: any,
  user: { id: string; email?: string | null },
) {
  const driverResult = await admin.from('drivers')
    .select('id,user_id,approval_status')
    .eq('user_id', user.id)
    .maybeSingle();
  if (driverResult.error) throw driverResult.error;
  if (!driverResult.data) throw new Error('Cadastro de motorista não encontrado.');
  const driver = driverResult.data as JsonMap;

  const existing = await admin.from('driver_connect_accounts')
    .select('*').eq('driver_id', driver.id).maybeSingle();
  if (existing.error) throw existing.error;
  if (existing.data?.stripe_account_id) {
    return retrieveAndPersistConnectAccount(
      admin,
      String(existing.data.stripe_account_id),
      String(driver.id),
      user.id,
    );
  }

  const profileResult = await admin.from('profiles')
    .select('name,phone,tax_document,tax_document_type')
    .eq('id', user.id).maybeSingle();
  if (profileResult.error) throw profileResult.error;
  const profile = (profileResult.data ?? {}) as JsonMap;
  const name = splitName(profile.name);
  const document = cleanDocument(profile.tax_document);
  const businessType = document.length === 14 ? 'company' : 'individual';
  const publicUrl = Deno.env.get('RIDERX_PUBLIC_URL')?.trim() || '';
  const payoutInterval = Deno.env.get('STRIPE_CONNECT_PAYOUT_INTERVAL')?.trim() || 'daily';
  const form = stripeForm({
    country: 'BR',
    'controller[fees][payer]': 'application',
    'controller[losses][payments]': 'application',
    'controller[stripe_dashboard][type]': 'express',
    'controller[requirement_collection]': 'stripe',
    email: user.email ?? undefined,
    business_type: businessType,
    'capabilities[card_payments][requested]': true,
    'capabilities[transfers][requested]': true,
    'settings[payouts][schedule][interval]': payoutInterval,
    'business_profile[mcc]': '4121',
    'business_profile[product_description]': 'Serviços de transporte realizados por motorista parceiro Rider X',
    'business_profile[url]': publicUrl || undefined,
    'individual[first_name]': businessType === 'individual' ? name.firstName : undefined,
    'individual[last_name]': businessType === 'individual' ? name.lastName : undefined,
    'individual[email]': businessType === 'individual' ? user.email ?? undefined : undefined,
    'individual[phone]': businessType === 'individual' ? profile.phone ?? undefined : undefined,
    'individual[id_number]': businessType === 'individual' && document.length === 11 ? document : undefined,
    'company[name]': businessType === 'company' ? profile.name : undefined,
    'company[phone]': businessType === 'company' ? profile.phone ?? undefined : undefined,
    'company[tax_id]': businessType === 'company' ? document : undefined,
    'metadata[user_id]': user.id,
    'metadata[driver_id]': driver.id,
    'metadata[source]': 'riderx_driver_app',
  });
  const account = await stripeRequest<StripeAccount>(
    '/v1/accounts',
    { method: 'POST', body: form },
    `connect-account-${driver.id}-br-capabilities-10-21`,
  );
  const local = await persistConnectAccount(
    admin,
    account,
    String(driver.id),
    user.id,
  );
  return { account, local };
}


function connectStateSecret() {
  const value = Deno.env.get('STRIPE_CONNECT_STATE_SECRET')?.trim() ||
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')?.trim() || '';
  if (!value) throw new Error('Segredo de retorno do Stripe Connect não configurado.');
  return value;
}

function base64UrlEncodeBytes(bytes: Uint8Array) {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function base64UrlEncode(value: string) {
  return base64UrlEncodeBytes(new TextEncoder().encode(value));
}

function base64UrlDecode(value: string) {
  const normalized = value.replace(/-/g, '+').replace(/_/g, '/');
  const padded = normalized + '='.repeat((4 - normalized.length % 4) % 4);
  const binary = atob(padded);
  return new TextDecoder().decode(Uint8Array.from(binary, (char) => char.charCodeAt(0)));
}

async function signConnectState(payload: string) {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(connectStateSecret()),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signature = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(payload));
  return base64UrlEncodeBytes(new Uint8Array(signature));
}

export async function createConnectStateToken(accountId: string) {
  const payload = base64UrlEncode(JSON.stringify({
    account_id: accountId,
    expires_at: Math.floor(Date.now() / 1000) + 60 * 60,
  }));
  return `${payload}.${await signConnectState(payload)}`;
}

export async function verifyConnectStateToken(token: string) {
  const [payload, signature] = token.split('.');
  if (!payload || !signature) throw new Error('Retorno Stripe Connect inválido.');
  const expected = await signConnectState(payload);
  if (expected.length !== signature.length) throw new Error('Assinatura Stripe Connect inválida.');
  let mismatch = 0;
  for (let index = 0; index < expected.length; index++) {
    mismatch |= expected.charCodeAt(index) ^ signature.charCodeAt(index);
  }
  if (mismatch !== 0) throw new Error('Assinatura Stripe Connect inválida.');
  const data = JSON.parse(base64UrlDecode(payload)) as { account_id?: string; expires_at?: number };
  if (!data.account_id || Number(data.expires_at ?? 0) < Math.floor(Date.now() / 1000)) {
    throw new Error('A sessão Stripe Connect expirou.');
  }
  return String(data.account_id);
}

export async function createHostedOnboardingLink(
  accountId: string,
  returnUrl: string,
  refreshUrl: string,
) {
  // Account Links são URLs de uso único. Nunca reutilize por idempotência.
  return stripeRequest<StripeAccountLink>(
    '/v1/account_links',
    {
      method: 'POST',
      body: stripeForm({
        account: accountId,
        refresh_url: refreshUrl,
        return_url: returnUrl,
        type: 'account_onboarding',
        'collection_options[fields]': 'eventually_due',
        'collection_options[future_requirements]': 'include',
      }),
    },
  );
}

export async function createDriverOnboardingLink(
  admin: any,
  user: { id: string; email?: string | null },
) {
  const { account, local } = await ensureDriverConnectAccount(admin, user);
  const supabaseUrl = Deno.env.get('SUPABASE_URL')?.replace(/\/$/, '') ?? '';
  if (!supabaseUrl) throw new Error('SUPABASE_URL não configurada.');
  const returnUrl = `${supabaseUrl}/functions/v1/stripe_connect_return?result=return`;
  const state = await createConnectStateToken(account.id);
  const refreshUrl = `${supabaseUrl}/functions/v1/stripe_connect_return?result=refresh&state=${encodeURIComponent(state)}`;
  const link = await createHostedOnboardingLink(account.id, returnUrl, refreshUrl);
  await admin.from('driver_connect_accounts').update({
    onboarding_status: local.onboarding_status === 'not_started' ? 'pending' : local.onboarding_status,
    updated_at: new Date().toISOString(),
  }).eq('id', local.id);
  return { url: link.url, expires_at: link.expires_at, account: local };
}

export async function createDriverLoginLink(
  admin: any,
  user: { id: string; email?: string | null },
) {
  const { account, local } = await ensureDriverConnectAccount(admin, user);
  if (!local.details_submitted) {
    throw new Error('Conclua primeiro a configuração dos recebimentos.');
  }
  const link = await stripeRequest<StripeLoginLink>(
    `/v1/accounts/${encodeURIComponent(account.id)}/login_links`,
    { method: 'POST', body: '' },
  );
  return { url: link.url, account: local };
}

export async function ensureDriverTransfer(admin: any, rideId: string) {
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

  const txResult = await admin.from('payment_transactions')
    .select('*')
    .or(`ride_id.eq.${ride.id},ride_request_id.eq.${ride.ride_request_id}`)
    .eq('provider', 'stripe')
    .in('status', ['approved', 'partially_refunded'])
    .in('payment_purpose', ['ride_fare', 'route_adjustment'])
    .order('created_at', { ascending: true });
  if (txResult.error) throw txResult.error;
  const transactions = (txResult.data ?? []) as JsonMap[];
  if (!transactions.length) throw new Error('Pagamento Stripe aprovado não encontrado para a corrida.');
  const transaction = transactions[0];
  const netPaid = transactions.reduce(
    (sum, item) => sum + Math.max(0, Number(item.amount ?? 0) - Number(item.refunded_amount ?? 0)),
    0,
  );

  const connectResult = await admin.from('driver_connect_accounts')
    .select('*').eq('driver_id', ride.driver_id).maybeSingle();
  if (connectResult.error) throw connectResult.error;
  const connect = connectResult.data as JsonMap | null;
  const grossAmount = Math.max(0, Number(ride.driver_earning ?? 0));
  const transferGroup = String(
    transaction.transfer_group || `ride_${ride.ride_request_id || ride.id}`,
  );
  const idempotencyKey = `driver-transfer-${ride.id}`;

  const existingResult = await admin.from('driver_transfers')
    .select('*').eq('ride_id', ride.id).maybeSingle();
  if (existingResult.error) throw existingResult.error;
  let local = existingResult.data as JsonMap | null;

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
      connect_account_id: connect?.id ?? null,
      stripe_account_id: connect?.stripe_account_id ?? null,
      transfer_group: transferGroup,
      idempotency_key: idempotencyKey,
      gross_amount: grossAmount.toFixed(2),
      debt_recovered_amount: debtRecovered.toFixed(2),
      amount: amount.toFixed(2),
      currency: 'BRL',
      status: amount <= 0
        ? 'wallet_settled'
        : connect?.transfers_enabled ? 'pending' : 'requires_onboarding',
      transferred_at: amount <= 0 ? new Date().toISOString() : null,
      failure_message: amount <= 0
        ? null
        : connect?.transfers_enabled ? null : 'Conclua a configuração de recebimentos Stripe.',
    }).select('*').single();
    if (inserted.error) {
      if (String(inserted.error.code ?? '') !== '23505') throw inserted.error;
      const concurrent = await admin.from('driver_transfers')
        .select('*').eq('ride_id', ride.id).single();
      if (concurrent.error) throw concurrent.error;
      local = concurrent.data as JsonMap;
      debtRecovered = Number(local.debt_recovered_amount ?? debtRecovered);
      amount = Number(local.amount ?? amount);
    } else {
      local = inserted.data as JsonMap;
    }
  }

  if (['transferred', 'partially_reversed', 'reversed', 'wallet_settled'].includes(String(local.status))) {
    return {
      required: true,
      transfer: local,
      duplicate: true,
      wallet_recovery: debtRecovered,
    };
  }
  if (amount <= 0) {
    const settled = await admin.from('driver_transfers').update({
      status: 'wallet_settled',
      transferred_at: local.transferred_at ?? new Date().toISOString(),
      failure_code: null,
      failure_message: null,
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (settled.error) throw settled.error;
    return { required: true, transfer: settled.data, wallet_settled: true };
  }
  if (!connect?.stripe_account_id || !connect.transfers_enabled || connect.onboarding_status !== 'enabled') {
    const pending = await admin.from('driver_transfers').update({
      connect_account_id: connect?.id ?? null,
      stripe_account_id: connect?.stripe_account_id ?? null,
      status: 'requires_onboarding',
      failure_message: 'O motorista precisa concluir a configuração de recebimentos.',
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (pending.error) throw pending.error;
    return { required: true, transfer: pending.data, requires_onboarding: true };
  }

  await admin.from('driver_transfers').update({
    status: 'processing',
    retry_count: Number(local.retry_count ?? 0) + 1,
    last_attempt_at: new Date().toISOString(),
    failure_code: null,
    failure_message: null,
    updated_at: new Date().toISOString(),
  }).eq('id', local.id);

  try {
    const transfer = await stripeRequest<StripeTransfer>(
      '/v1/transfers',
      {
        method: 'POST',
        body: stripeForm({
          amount: Math.round(amount * 100),
          currency: 'brl',
          destination: connect.stripe_account_id,
          transfer_group: transferGroup,
          source_transaction: transactions.length === 1 && netPaid >= amount
            ? transaction.stripe_charge_id || undefined
            : undefined,
          'metadata[ride_id]': ride.id,
          'metadata[ride_request_id]': ride.ride_request_id,
          'metadata[transaction_id]': transaction.id,
          'metadata[driver_id]': ride.driver_id,
          'metadata[gross_amount]': grossAmount.toFixed(2),
          'metadata[debt_recovered_amount]': debtRecovered.toFixed(2),
        }),
      },
      idempotencyKey,
    );
    const updated = await admin.from('driver_transfers').update({
      connect_account_id: connect.id,
      stripe_account_id: destinationId(transfer.destination) || connect.stripe_account_id,
      stripe_transfer_id: transfer.id,
      status: transfer.reversed ? 'reversed' : 'transferred',
      raw_response: transfer,
      transferred_at: new Date().toISOString(),
      reversed_amount: Number(transfer.amount_reversed ?? 0) / 100,
      failure_code: null,
      failure_message: null,
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (updated.error) throw updated.error;
    return { required: true, transfer: updated.data, wallet_recovery: debtRecovered };
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    const failed = await admin.from('driver_transfers').update({
      status: 'failed',
      failure_message: message.slice(0, 800),
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (failed.error) throw failed.error;
    return { required: true, transfer: failed.data, error: message };
  }
}

export async function processPendingDriverTransfers(admin: any, driverId: string) {
  const rows = await admin.from('driver_transfers')
    .select('ride_id')
    .eq('driver_id', driverId)
    .in('status', ['pending', 'requires_onboarding', 'failed'])
    .order('created_at')
    .limit(25);
  if (rows.error) throw rows.error;
  const results = [];
  for (const item of rows.data ?? []) {
    results.push(await ensureDriverTransfer(admin, String(item.ride_id)));
  }
  return results;
}

export async function reverseDriverTransferForRefund(
  admin: any,
  transactionId: string,
  refundAmount: number,
  refundReference?: string,
) {
  const txResult = await admin.from('payment_transactions')
    .select('id,ride_id,amount').eq('id', transactionId).maybeSingle();
  if (txResult.error) throw txResult.error;
  if (!txResult.data?.ride_id) return { required: false };
  const transferResult = await admin.from('driver_transfers')
    .select('*').eq('ride_id', txResult.data.ride_id).maybeSingle();
  if (transferResult.error) throw transferResult.error;
  const transfer = transferResult.data as JsonMap | null;
  if (!transfer) return { required: false };

  const rideResult = await admin.from('rides')
    .select('driver_earning,final_price').eq('id', txResult.data.ride_id).single();
  if (rideResult.error) throw rideResult.error;
  const finalPrice = Math.max(0.01, Number(rideResult.data.final_price ?? txResult.data.amount ?? 0));
  const driverShare = Math.min(1, Math.max(0, Number(rideResult.data.driver_earning ?? 0) / finalPrice));
  const driverRefund = Math.max(0, refundAmount * driverShare);

  const alreadyReversed = Number(transfer.reversed_amount ?? 0);
  const remainingTransfer = Math.max(0, Number(transfer.amount ?? 0) - alreadyReversed);
  const transferReversalAmount = Math.min(remainingTransfer, driverRefund);
  const remainingDriverRefund = Math.max(0, driverRefund - transferReversalAmount);
  const walletRecoveryRemaining = Math.max(
    0,
    Number(transfer.debt_recovered_amount ?? 0)
      - Number(transfer.debt_recovery_reversed_amount ?? 0),
  );
  const walletReversalAmount = Math.min(walletRecoveryRemaining, remainingDriverRefund);

  let stripeReversal: Record<string, unknown> | null = null;
  let status = String(transfer.status);
  if (transferReversalAmount >= 0.01 && transfer.stripe_transfer_id) {
    const targetReversal = alreadyReversed + transferReversalAmount;
    stripeReversal = await stripeRequest<Record<string, unknown>>(
      `/v1/transfers/${encodeURIComponent(String(transfer.stripe_transfer_id))}/reversals`,
      {
        method: 'POST',
        body: stripeForm({
          amount: Math.round(transferReversalAmount * 100),
          'metadata[driver_transfer_id]': transfer.id,
          'metadata[payment_transaction_id]': transactionId,
        }),
      },
      `transfer-reversal-${transfer.id}-${Math.round(targetReversal * 100)}`,
    );
    const reversedAmount = Math.min(Number(transfer.amount), targetReversal);
    status = reversedAmount >= Number(transfer.amount) - 0.009
      ? 'reversed'
      : 'partially_reversed';
    const updated = await admin.from('driver_transfers').update({
      status,
      reversed_amount: reversedAmount.toFixed(2),
      reversed_at: new Date().toISOString(),
      raw_response: { transfer: transfer.raw_response ?? {}, reversal: stripeReversal },
      updated_at: new Date().toISOString(),
    }).eq('id', transfer.id);
    if (updated.error) throw updated.error;
  }

  let walletReversal: JsonMap | null = null;
  if (walletReversalAmount >= 0.01) {
    const result = await admin.rpc('reverse_driver_wallet_recovery_rpc', {
      p_driver_transfer_id: transfer.id,
      p_amount: walletReversalAmount,
      p_source_key: `refund:${transactionId}:${refundReference || Math.round(refundAmount * 100)}:wallet-recovery`,
    });
    if (result.error) throw result.error;
    walletReversal = result.data as JsonMap;
  }

  if (transferReversalAmount < 0.01 && walletReversalAmount < 0.01) {
    return { required: false, duplicate: true };
  }
  return {
    required: true,
    status,
    amount: transferReversalAmount,
    wallet_amount: walletReversalAmount,
    reversal: stripeReversal,
    wallet_reversal: walletReversal,
  };
}
