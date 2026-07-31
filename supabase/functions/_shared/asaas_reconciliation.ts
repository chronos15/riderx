import {
  asaasPaymentState,
  asaasTransferState,
  findAsaasPaymentByExternalReference,
  findAsaasTransferByExternalReference,
  retrieveAsaasPayment,
  retrieveAsaasTransfer,
  safeAsaasPayment,
  safeAsaasTransfer,
  type AsaasPayment,
  type AsaasTransfer,
} from './asaas.ts';
import { ensureAsaasDriverPayout } from './asaas_payout.ts';
import { reverseDriverPayoutForRefund } from './driver_payout_refund.ts';
import { rideRecipients, sendPushToUsers } from './push.ts';

type JsonMap = Record<string, any>;
export const FINANCIAL_BACKEND_VERSION = '10.46.7';
const money = (value: unknown) => Math.round((Number(value ?? 0) + Number.EPSILON) * 100) / 100;

export class UnmatchedAsaasEventError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'UnmatchedAsaasEventError';
  }
}

function refundedAmount(payment: JsonMap) {
  const refunds = Array.isArray(payment.refunds) ? payment.refunds : [];
  return money(refunds.reduce((sum, item) => sum + Number(item?.value ?? 0), 0));
}

function effectiveTransactionStatus(currentValue: unknown, nextValue: unknown) {
  const current = String(currentValue ?? '').toLowerCase();
  const next = String(nextValue ?? '').toLowerCase();
  if (!current) return next;
  if (current === 'refunded') return 'refunded';
  if (current === 'partially_refunded') {
    return ['refunded', 'charged_back'].includes(next) ? next : 'partially_refunded';
  }
  if (current === 'refund_pending') {
    return ['refunded', 'partially_refunded', 'charged_back'].includes(next) ? next : 'refund_pending';
  }
  if (current === 'approved') {
    return ['refund_pending', 'refunded', 'partially_refunded', 'charged_back'].includes(next) ? next : 'approved';
  }
  if (current === 'charged_back') return 'charged_back';
  return next || current;
}

function ridePaymentStatus(transactionStatus: string) {
  switch (transactionStatus) {
    case 'approved': return 'paid';
    case 'refund_pending': return 'refund_pending';
    case 'partially_refunded': return 'partially_refunded';
    case 'refunded': return 'refunded';
    case 'charged_back': return 'charged_back';
    case 'cancelled': return 'cancelled';
    default: return 'pending';
  }
}

function walletTopupStatus(transactionStatus: string) {
  switch (transactionStatus) {
    case 'approved': return 'paid';
    case 'refund_pending': return 'refund_pending';
    case 'partially_refunded': return 'partially_refunded';
    case 'refunded': return 'refunded';
    case 'expired': return 'expired';
    case 'cancelled': return 'cancelled';
    case 'failed':
    case 'rejected': return 'failed';
    default: return 'processing';
  }
}

function assertPaymentMatchesLocal(local: JsonMap, payment: AsaasPayment, context: string) {
  if (String(payment.billingType ?? '').trim() && String(payment.billingType).toUpperCase() !== 'PIX') {
    throw new Error(`${context}: a cobrança Asaas não é Pix.`);
  }
  if (money(payment.value) !== money(local.amount)) {
    throw new Error(`${context}: valor remoto ${money(payment.value)} diverge do valor local ${money(local.amount)}.`);
  }
  const expectedReference = String(local.provider_external_reference ?? local.external_reference ?? '').trim();
  const remoteReference = String(payment.externalReference ?? '').trim();
  if (expectedReference && remoteReference && expectedReference !== remoteReference) {
    throw new Error(`${context}: externalReference do Asaas não corresponde ao registro Rider X.`);
  }
  const expectedCustomer = String(local.provider_customer_id ?? '').trim();
  const remoteCustomer = String(payment.customer ?? '').trim();
  if (expectedCustomer && remoteCustomer && expectedCustomer !== remoteCustomer) {
    throw new Error(`${context}: cliente Asaas não corresponde ao usuário da transação.`);
  }
}

async function notifyRouteChange(admin: any, transaction: JsonMap) {
  if (!transaction.route_change_id) return;
  const change = await admin.from('ride_route_changes').select('change_type')
    .eq('id', transaction.route_change_id).maybeSingle();
  if (change.error) throw change.error;
  const recipients = await rideRecipients(transaction.ride_id || null, transaction.ride_request_id || null);
  if (!recipients.driverUserId) return;
  await sendPushToUsers([{ userId: recipients.driverUserId, appType: 'driver' }], {
    eventType: 'ride_route_changed', kind: 'ride_update',
    title: change.data?.change_type === 'pickup' ? 'Ponto de embarque alterado' : 'Destino alterado',
    body: 'O Pix foi confirmado e a nova rota está disponível.',
    data: {
      ride_id: transaction.ride_id || '', ride_request_id: transaction.ride_request_id || '',
      route_change_id: transaction.route_change_id, screen: 'active_ride',
    },
    idempotencyKey: `asaas-route-change:${transaction.route_change_id}:paid`,
  });
}

export async function settleAsaasRidePayment(admin: any, transaction: JsonMap, payment: AsaasPayment) {
  assertPaymentMatchesLocal(transaction, payment, 'Pagamento da corrida');
  const mapped = asaasPaymentState(payment.status);
  const effectiveStatus = effectiveTransactionStatus(transaction.status, mapped.transaction);
  const now = new Date().toISOString();
  const previousRefunded = money(transaction.refunded_amount);
  const currentRefunded = refundedAmount(payment);
  const refundDelta = Math.max(0, money(currentRefunded - previousRefunded));
  const paidAt = payment.paymentDate || payment.clientPaymentDate || payment.confirmedDate || null;
  if (refundDelta >= 0.01) {
    await reverseDriverPayoutForRefund(
      admin,
      transaction.id,
      refundDelta,
      `asaas-payment:${payment.id}:refunded-total:${Math.round(currentRefunded * 100)}`,
    );
  }

  const transactionPatch: JsonMap = {
    status: effectiveStatus,
    status_detail: String(payment.status ?? '').toLowerCase(),
    provider_status: String(payment.status ?? '').toUpperCase() || null,
    refunded_amount: currentRefunded.toFixed(2),
    provider_receipt_url: payment.transactionReceiptUrl || payment.invoiceUrl || null,
    provider_payment_id: payment.id,
    provider_external_reference: payment.externalReference || transaction.provider_external_reference || transaction.external_reference,
    raw_response: safeAsaasPayment(payment),
    last_provider_sync_at: now,
    reconciliation_attempts: Number(transaction.reconciliation_attempts ?? 0) + 1,
    reconciliation_error: null,
    updated_at: now,
  };
  if (effectiveStatus === 'approved') transactionPatch.paid_at = paidAt || transaction.paid_at || now;
  if (currentRefunded > 0) transactionPatch.refunded_at = now;
  const update = await admin.from('payment_transactions').update(transactionPatch)
    .eq('id', transaction.id).select('*').single();
  if (update.error) throw update.error;
  const updatedTransaction = update.data as JsonMap;

  const common: JsonMap = {
    payment_status: ridePaymentStatus(effectiveStatus),
    payment_provider: 'asaas',
    payment_reference: payment.id,
    updated_at: now,
  };
  if (effectiveStatus === 'approved') {
    common.paid_at = paidAt || transaction.paid_at || now;
    common.payment_error = null;
  }
  if (effectiveStatus === 'refunded') common.refunded_at = now;
  if (transaction.ride_request_id) {
    common.payment_refunded_amount = currentRefunded;
    const result = await admin.from('ride_requests').update(common).eq('id', transaction.ride_request_id);
    if (result.error) throw result.error;
  }
  if (transaction.ride_id) {
    const result = await admin.from('rides').update(common).eq('id', transaction.ride_id);
    if (result.error) throw result.error;
  }

  if (effectiveStatus === 'approved') {
    if (transaction.route_change_id) {
      const activation = await admin.rpc('apply_ride_route_change_rpc', {
        p_route_change_id: transaction.route_change_id,
        p_client_id: transaction.user_id,
        p_transaction_id: transaction.id,
        p_provider_refund_ids: [],
      });
      if (activation.error && !String(activation.error.message ?? '').toLowerCase().includes('aplicad')) throw activation.error;
      await notifyRouteChange(admin, transaction);
    } else if (transaction.ride_request_id) {
      const activation = await admin.rpc('activate_paid_ride_request_rpc', {
        p_ride_request_id: transaction.ride_request_id,
        p_transaction_id: transaction.id,
      });
      if (activation.error && !String(activation.error.message ?? '').toLowerCase().includes('search')) throw activation.error;
    }
    if (transaction.ride_id) {
      const ride = await admin.from('rides').select('status').eq('id', transaction.ride_id).maybeSingle();
      if (ride.error) throw ride.error;
      if (ride.data?.status === 'completed') await ensureAsaasDriverPayout(admin, transaction.ride_id);
    }
  }
  return updatedTransaction;
}

export async function settleAsaasWalletTopup(admin: any, topup: JsonMap, payment: AsaasPayment) {
  assertPaymentMatchesLocal(topup, payment, 'Regularização da carteira');
  const mapped = asaasPaymentState(payment.status);
  const currentTransactionState = topup.status === 'paid' ? 'approved' : topup.status;
  const effectiveStatus = effectiveTransactionStatus(currentTransactionState, mapped.transaction);
  const now = new Date().toISOString();
  const previousRefunded = money(topup.refunded_amount);
  const currentRefunded = refundedAmount(payment);
  const refundDelta = Math.max(0, money(currentRefunded - previousRefunded));
  if (refundDelta >= 0.01) {
    const reversal = await admin.rpc('reverse_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_amount: refundDelta,
      p_source_key: `asaas-topup-refund:${topup.id}:refunded-total:${Math.round(currentRefunded * 100)}`,
    });
    if (reversal.error) throw reversal.error;
  }

  const patch: JsonMap = {
    status: walletTopupStatus(effectiveStatus),
    asaas_payment_id: payment.id,
    provider_receipt_url: payment.transactionReceiptUrl || payment.invoiceUrl || null,
    status_detail: String(payment.status ?? '').toLowerCase(),
    provider_status: String(payment.status ?? '').toUpperCase() || null,
    refunded_amount: currentRefunded.toFixed(2),
    refunded_at: currentRefunded > 0 ? now : topup.refunded_at,
    raw_response: safeAsaasPayment(payment),
    last_provider_sync_at: now,
    reconciliation_attempts: Number(topup.reconciliation_attempts ?? 0) + 1,
    reconciliation_error: null,
    updated_at: now,
  };
  if (effectiveStatus === 'approved') patch.paid_at = payment.paymentDate || payment.clientPaymentDate || topup.paid_at || now;
  const update = await admin.from('driver_wallet_topups').update(patch).eq('id', topup.id).select('*').single();
  if (update.error) throw update.error;
  if (effectiveStatus === 'approved') {
    const settlement = await admin.rpc('settle_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_provider_payment_id: payment.id,
      p_paid_amount: Number(payment.value ?? topup.amount),
    });
    if (settlement.error) throw settlement.error;
  }
  return update.data as JsonMap;
}

async function locateRidePayment(admin: any, payment: AsaasPayment) {
  const paymentId = String(payment.id ?? '').trim();
  const externalReference = String(payment.externalReference ?? '').trim();
  let transaction = await admin.from('payment_transactions').select('*')
    .eq('provider', 'asaas').eq('provider_payment_id', paymentId).maybeSingle();
  if (transaction.error) throw transaction.error;
  if (!transaction.data && externalReference) {
    transaction = await admin.from('payment_transactions').select('*')
      .eq('provider', 'asaas').eq('provider_external_reference', externalReference).maybeSingle();
    if (transaction.error) throw transaction.error;
  }
  if (!transaction.data && externalReference) {
    transaction = await admin.from('payment_transactions').select('*')
      .eq('provider', 'asaas').eq('external_reference', externalReference).maybeSingle();
    if (transaction.error) throw transaction.error;
  }
  return transaction.data as JsonMap | null;
}

async function locateWalletTopup(admin: any, payment: AsaasPayment) {
  const paymentId = String(payment.id ?? '').trim();
  const externalReference = String(payment.externalReference ?? '').trim();
  let topup = await admin.from('driver_wallet_topups').select('*')
    .eq('provider', 'asaas').eq('asaas_payment_id', paymentId).maybeSingle();
  if (topup.error) throw topup.error;
  if (!topup.data && externalReference.startsWith('driver-wallet:')) {
    const topupId = externalReference.slice('driver-wallet:'.length).trim();
    if (topupId) {
      topup = await admin.from('driver_wallet_topups').select('*')
        .eq('id', topupId).eq('provider', 'asaas').maybeSingle();
      if (topup.error) throw topup.error;
    }
  }
  return topup.data as JsonMap | null;
}

export async function applyAsaasPayment(admin: any, paymentInput: AsaasPayment, options: { retrieveCanonical?: boolean } = {}) {
  const paymentId = String(paymentInput.id ?? '').trim();
  if (!paymentId) throw new Error('Pagamento Asaas sem identificador.');
  const payment = options.retrieveCanonical === false ? paymentInput : await retrieveAsaasPayment(paymentId);
  const transaction = await locateRidePayment(admin, payment);
  if (transaction) {
    const settled = await settleAsaasRidePayment(admin, transaction, payment);
    return { matched: true, entity: 'payment_transaction', entity_id: transaction.id, status: settled.status, payment };
  }
  const topup = await locateWalletTopup(admin, payment);
  if (topup) {
    const settled = await settleAsaasWalletTopup(admin, topup, payment);
    return { matched: true, entity: 'driver_wallet_topup', entity_id: topup.id, status: settled.status, payment };
  }
  throw new UnmatchedAsaasEventError(
    `Cobrança Asaas ${paymentId} ainda não possui transação local correspondente (${String(payment.externalReference ?? 'sem referência')}).`,
  );
}

async function settlePendingRefundAfterTransfer(admin: any, transfer: JsonMap, remoteStatus: string) {
  if (money(transfer.pending_refund_reconciliation_amount) < 0.01) return;
  if (!['transferred', 'failed'].includes(remoteStatus)) return;
  const result = await admin.rpc('finalize_pending_driver_payout_refund_rpc', {
    p_driver_transfer_id: transfer.id,
    p_remote_status: remoteStatus,
  });
  if (result.error) throw result.error;
}

async function locateTransfer(admin: any, transfer: AsaasTransfer) {
  const transferId = String(transfer.id ?? '').trim();
  let local = await admin.from('driver_transfers').select('*')
    .eq('provider', 'asaas').eq('asaas_transfer_id', transferId).maybeSingle();
  if (local.error) throw local.error;
  if (!local.data && transfer.externalReference) {
    local = await admin.from('driver_transfers').select('*')
      .eq('provider', 'asaas').eq('provider_external_reference', String(transfer.externalReference)).maybeSingle();
    if (local.error) throw local.error;
  }
  return local.data as JsonMap | null;
}

export async function applyAsaasTransfer(admin: any, transferInput: AsaasTransfer, options: { retrieveCanonical?: boolean } = {}) {
  const transferId = String(transferInput.id ?? '').trim();
  if (!transferId) throw new Error('Transferência Asaas sem identificador.');
  const transfer = options.retrieveCanonical === false ? transferInput : await retrieveAsaasTransfer(transferId);
  const local = await locateTransfer(admin, transfer);
  if (!local) {
    throw new UnmatchedAsaasEventError(
      `Transferência Asaas ${transferId} ainda não possui repasse local correspondente (${String(transfer.externalReference ?? 'sem referência')}).`,
    );
  }
  const remoteStatus = asaasTransferState(transfer.status);
  await settlePendingRefundAfterTransfer(admin, local, remoteStatus);
  const refreshed = await admin.from('driver_transfers').select('*').eq('id', local.id).single();
  if (refreshed.error) throw refreshed.error;
  const current = refreshed.data as JsonMap;
  let status = remoteStatus;
  if (remoteStatus === 'transferred' && money(current.reversed_amount) > 0) {
    status = money(current.reversed_amount) >= money(current.amount) - 0.009 ? 'reversed' : 'partially_reversed';
  }
  const now = new Date().toISOString();
  const updated = await admin.from('driver_transfers').update({
    status,
    asaas_transfer_id: String(transfer.id),
    provider_status: String(transfer.status ?? '').toUpperCase() || null,
    provider_external_reference: transfer.externalReference || current.provider_external_reference || null,
    provider_receipt_url: transfer.transactionReceiptUrl || current.provider_receipt_url || null,
    provider_end_to_end_id: transfer.endToEndIdentifier || current.provider_end_to_end_id || null,
    failure_code: remoteStatus === 'failed' ? 'asaas_transfer_failed' : null,
    failure_message: transfer.failReason || null,
    transferred_at: remoteStatus === 'transferred' ? (current.transferred_at || now) : current.transferred_at,
    raw_response: safeAsaasTransfer(transfer),
    last_provider_sync_at: now,
    reconciliation_attempts: Number(current.reconciliation_attempts ?? 0) + 1,
    reconciliation_error: null,
    updated_at: now,
  }).eq('id', current.id).select('*').single();
  if (updated.error) throw updated.error;
  return { matched: true, entity: 'driver_transfer', entity_id: current.id, status, transfer };
}

export async function recoverAsaasPaymentByReference(admin: any, local: JsonMap, kind: 'payment' | 'topup') {
  const reference = String(
    kind === 'payment'
      ? local.provider_external_reference ?? local.external_reference
      : `driver-wallet:${local.id}`,
  ).trim();
  if (!reference) return null;
  const payment = await findAsaasPaymentByExternalReference(reference);
  if (!payment) return null;
  if (kind === 'payment') {
    const linked = await admin.from('payment_transactions').update({
      provider_payment_id: payment.id,
      provider_status: String(payment.status ?? '').toUpperCase() || null,
      last_provider_sync_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    }).eq('id', local.id).select('*').single();
    if (linked.error) throw linked.error;
    return applyAsaasPayment(admin, payment, { retrieveCanonical: false });
  }
  const linked = await admin.from('driver_wallet_topups').update({
    asaas_payment_id: payment.id,
    provider_status: String(payment.status ?? '').toUpperCase() || null,
    last_provider_sync_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  }).eq('id', local.id).select('*').single();
  if (linked.error) throw linked.error;
  return applyAsaasPayment(admin, payment, { retrieveCanonical: false });
}

export async function recoverAsaasTransferByReference(admin: any, local: JsonMap) {
  const reference = String(local.provider_external_reference ?? '').trim();
  if (!reference) return null;
  const transfer = await findAsaasTransferByExternalReference(reference);
  if (!transfer) return null;
  const linked = await admin.from('driver_transfers').update({
    asaas_transfer_id: transfer.id,
    provider_status: String(transfer.status ?? '').toUpperCase() || null,
    last_provider_sync_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  }).eq('id', local.id).select('*').single();
  if (linked.error) throw linked.error;
  return applyAsaasTransfer(admin, transfer, { retrieveCanonical: false });
}
