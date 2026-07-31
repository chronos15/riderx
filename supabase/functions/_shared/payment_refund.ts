import { stripeForm, stripeRequest } from './stripe.ts';
import {
  asaasPaymentState,
  refundAsaasPayment,
  retrieveAsaasPayment,
  safeAsaasPayment,
  type AsaasPayment,
} from './asaas.ts';
import { reverseDriverPayoutForRefund } from './driver_payout_refund.ts';

type SupabaseAdmin = { from: (table: string) => any };
type PaymentTransaction = {
  id: string; ride_id?: string | null; ride_request_id?: string | null;
  provider: string; provider_payment_id?: string | null; status: string;
  amount: number | string; refunded_amount?: number | string | null; raw_response?: unknown;
};
const money = (value: unknown) => Math.round((Number(value ?? 0) + Number.EPSILON) * 100) / 100;

function asaasRefundedAmount(payment: AsaasPayment) {
  const refunds = Array.isArray(payment.refunds) ? payment.refunds : [];
  return money(refunds.reduce((sum, item) => sum + Number(item?.value ?? 0), 0));
}

export async function refundRideRequestPayment(admin: SupabaseAdmin, rideRequestId: string, cancellationFee: number) {
  const { data: transaction, error } = await admin.from('payment_transactions').select('*')
    .eq('ride_request_id', rideRequestId)
    .in('provider', ['stripe','asaas'])
    .in('status', ['approved','refund_pending','partially_refunded'])
    .order('created_at', { ascending: false }).limit(1).maybeSingle();
  if (error) throw error;
  if (!transaction) return { required: false, status: 'not_paid', refund_amount: 0, retained_amount: 0 };
  return refundTransaction(admin, transaction as PaymentTransaction, cancellationFee);
}

export async function refundTransaction(admin: SupabaseAdmin, transaction: PaymentTransaction, cancellationFee: number) {
  if (!['stripe','asaas'].includes(transaction.provider) || !transaction.provider_payment_id) {
    throw new Error('A transação aprovada não possui referência válida do provedor original.');
  }
  const paidAmount = money(transaction.amount);
  const retainedAmount = Math.min(paidAmount, Math.max(0, money(cancellationFee)));
  const desiredRefund = money(paidAmount - retainedAmount);
  let alreadyRefunded = money(transaction.refunded_amount);
  if (desiredRefund <= alreadyRefunded) return {
    required: true, duplicate: true,
    status: retainedAmount > 0 ? 'partially_refunded' : 'refunded',
    refund_amount: desiredRefund, retained_amount: retainedAmount,
  };
  if (desiredRefund <= 0) {
    await updateFinancialState(admin, transaction, 'approved', 0, retainedAmount, null);
    return { required: true, status: 'approved', refund_amount: 0, retained_amount: retainedAmount };
  }

  const fullRefund = desiredRefund >= paidAmount - 0.009;
  const idempotencyKey = `refund-${transaction.id}-${Math.round(desiredRefund * 100)}`;
  await admin.from('payment_transactions').update({
    status: 'refund_pending',
    reconciliation_error: null,
    updated_at: new Date().toISOString(),
  }).eq('id', transaction.id);

  if (transaction.provider === 'asaas') {
    // Primeiro consulta o provedor: uma resposta de rede pode ter sido perdida
    // depois que o Asaas aceitou o estorno.
    let current = await retrieveAsaasPayment(String(transaction.provider_payment_id));
    let remoteRefunded = asaasRefundedAmount(current);
    let refundRequest: Record<string, unknown> | null = null;
    if (remoteRefunded + 0.009 < desiredRefund) {
      const remaining = money(desiredRefund - remoteRefunded);
      refundRequest = await refundAsaasPayment(
        String(transaction.provider_payment_id),
        remaining,
        `Estorno Rider X ${transaction.ride_id || transaction.ride_request_id || transaction.id}`,
      );
      // O Asaas pode processar a devolução de forma assíncrona. O estado local
      // só é concluído depois de a consulta/webhook confirmar o valor devolvido.
      current = await retrieveAsaasPayment(String(transaction.provider_payment_id));
      remoteRefunded = asaasRefundedAmount(current);
    }

    const confirmedDelta = Math.max(0, money(remoteRefunded - alreadyRefunded));
    const state = asaasPaymentState(current.status);
    const confirmed = remoteRefunded + 0.009 >= desiredRefund &&
      ['refunded','partially_refunded'].includes(state.transaction);
    if (!confirmed) {
      await admin.from('payment_transactions').update({
        status: 'refund_pending',
        status_detail: 'asaas_refund_processing',
        provider_status: String(current.status ?? '').toUpperCase() || null,
        last_provider_sync_at: new Date().toISOString(),
        reconciliation_error: null,
        raw_response: {
          payment: safeAsaasPayment(current),
          refund_request: refundRequest,
        },
        updated_at: new Date().toISOString(),
      }).eq('id', transaction.id);
      return {
        required: true,
        pending: true,
        status: 'refund_pending',
        provider: 'asaas',
        refund_amount: desiredRefund,
        confirmed_refund_amount: remoteRefunded,
        retained_amount: retainedAmount,
      };
    }

    const transferReversal = confirmedDelta >= 0.01
      ? await reverseDriverPayoutForRefund(
        admin,
        transaction.id,
        confirmedDelta,
        String((refundRequest as Record<string, unknown> | null)?.id ?? idempotencyKey),
      )
      : { required: false, duplicate: true };
    const status = fullRefund ? 'refunded' : 'partially_refunded';
    await updateFinancialState(admin, transaction, status, remoteRefunded, retainedAmount, {
      provider_refund: refundRequest,
      payment: safeAsaasPayment(current),
      driver_payout_reconciliation: transferReversal,
    });
    return {
      required: true, status, provider: 'asaas',
      refund_amount: remoteRefunded, retained_amount: retainedAmount,
      provider_refund: refundRequest, transfer_reversal: transferReversal,
    };
  }

  const amountToRefund = money(desiredRefund - alreadyRefunded);
  const providerRefund = await stripeRequest<Record<string, unknown>>('/v1/refunds', {
    method: 'POST',
    body: stripeForm({
      payment_intent: transaction.provider_payment_id,
      amount: fullRefund && alreadyRefunded <= 0 ? undefined : Math.round(amountToRefund * 100),
      reverse_transfer: false,
      'metadata[transaction_id]': transaction.id,
      'metadata[ride_id]': transaction.ride_id ?? undefined,
    }),
  }, idempotencyKey);
  const transferReversal = await reverseDriverPayoutForRefund(
    admin, transaction.id, amountToRefund,
    String(providerRefund.id ?? idempotencyKey),
  );
  const status = fullRefund ? 'refunded' : 'partially_refunded';
  await updateFinancialState(admin, transaction, status, desiredRefund, retainedAmount, {
    provider_refund: providerRefund, driver_payout_reconciliation: transferReversal,
  });
  return {
    required: true, status, provider: 'stripe',
    refund_amount: desiredRefund, retained_amount: retainedAmount,
    provider_refund: providerRefund, transfer_reversal: transferReversal,
  };
}

async function updateFinancialState(
  admin: SupabaseAdmin, transaction: PaymentTransaction, status: string,
  refundedAmount: number, retainedAmount: number, refund: Record<string, unknown> | null,
) {
  const now = new Date().toISOString();
  const fullyRefunded = status === 'refunded';
  await admin.from('payment_transactions').update({
    status, refunded_amount: refundedAmount, retained_amount: retainedAmount,
    refunded_at: refundedAmount > 0 ? now : null,
    raw_response: refund ? { payment: transaction.raw_response ?? {}, ...refund } : transaction.raw_response ?? {},
    updated_at: now,
  }).eq('id', transaction.id);
  if (transaction.ride_request_id) {
    await admin.from('ride_requests').update({
      payment_status: status === 'approved' ? 'paid' : status,
      payment_refunded_amount: refundedAmount, payment_retained_amount: retainedAmount,
      refunded_at: fullyRefunded ? now : null,
      cancellation_fee_status: retainedAmount > 0 ? 'paid' : 'not_applicable', updated_at: now,
    }).eq('id', transaction.ride_request_id);
    await admin.from('ride_cancellations').update({ fee_status: retainedAmount > 0 ? 'paid' : 'not_applicable' })
      .eq('ride_request_id', transaction.ride_request_id);
  }
  if (transaction.ride_id) {
    await admin.from('rides').update({
      payment_status: status === 'approved' ? 'paid' : status,
      refunded_at: fullyRefunded ? now : null,
      cancellation_fee_status: retainedAmount > 0 ? 'paid' : 'not_applicable', updated_at: now,
    }).eq('id', transaction.ride_id);
  }
}
