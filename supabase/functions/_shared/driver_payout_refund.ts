import { reverseDriverTransferForRefund as reverseStripeTransfer } from './stripe_connect.ts';

type JsonMap = Record<string, any>;
const money = (value: unknown) => Math.round((Number(value ?? 0) + Number.EPSILON) * 100) / 100;

export async function reverseDriverPayoutForRefund(
  admin: any,
  transactionId: string,
  refundAmount: number,
  refundReference?: string,
) {
  const txResult = await admin.from('payment_transactions')
    .select('id,ride_id,ride_request_id,amount,provider').eq('id', transactionId).maybeSingle();
  if (txResult.error) throw txResult.error;
  const transaction = txResult.data as JsonMap | null;
  if (!transaction) return { required: false };

  let rideId = String(transaction.ride_id ?? '');
  if (!rideId && transaction.ride_request_id) {
    const rideResult = await admin.from('rides').select('id')
      .eq('ride_request_id', transaction.ride_request_id).maybeSingle();
    if (rideResult.error) throw rideResult.error;
    rideId = String(rideResult.data?.id ?? '');
  }
  if (!rideId) return { required: false };

  const transferResult = await admin.from('driver_transfers').select('*').eq('ride_id', rideId).maybeSingle();
  if (transferResult.error) throw transferResult.error;
  const transfer = transferResult.data as JsonMap | null;
  if (!transfer) return { required: false };
  if (String(transfer.provider ?? 'stripe') === 'stripe') {
    return reverseStripeTransfer(admin, transactionId, refundAmount, refundReference);
  }

  const rideResult = await admin.from('rides').select('driver_earning,final_price').eq('id', rideId).single();
  if (rideResult.error) throw rideResult.error;
  const finalPrice = Math.max(0.01, Number(rideResult.data.final_price ?? transaction.amount ?? 0));
  const driverShare = Math.min(1, Math.max(0, Number(rideResult.data.driver_earning ?? 0) / finalPrice));
  const driverRefund = money(Math.max(0, refundAmount) * driverShare);
  if (driverRefund < 0.01) return { required: false };

  const alreadyReversed = money(transfer.reversed_amount);
  const transferRemaining = Math.max(0, money(transfer.amount) - alreadyReversed);
  const externalAmount = Math.min(transferRemaining, driverRefund);
  const walletRecoveryRemaining = Math.max(
    0,
    money(transfer.debt_recovered_amount) - money(transfer.debt_recovery_reversed_amount),
  );
  const walletAmount = Math.min(walletRecoveryRemaining, Math.max(0, driverRefund - externalAmount));
  const reference = refundReference || `${Math.round(refundAmount * 100)}`;
  let externalResult: JsonMap | null = null;

  if (externalAmount >= 0.01) {
    const status = String(transfer.status ?? 'pending');
    if (['transferred','partially_reversed','reversed'].includes(status)) {
      // O Pix já saiu: a parte do motorista volta como dívida na carteira.
      const result = await admin.rpc('reconcile_external_driver_payout_refund_rpc', {
        p_driver_transfer_id: transfer.id,
        p_amount: externalAmount,
        p_source_key: `refund:${transactionId}:${reference}:asaas-payout`,
        p_provider_refund_id: reference,
      });
      if (result.error) throw result.error;
      externalResult = result.data as JsonMap;
    } else {
      // Para repasses ainda não concluídos, o banco registra a ação por uma
      // chave única e aplica a retenção de forma atômica. Repetir o mesmo
      // webhook/recovery não duplica o valor pendente nem reduz o repasse duas vezes.
      const action = await admin.rpc('register_unsettled_driver_payout_refund_rpc', {
        p_driver_transfer_id: transfer.id,
        p_amount: externalAmount,
        p_source_key: `refund:${transactionId}:${reference}:asaas-payout`,
      });
      if (action.error) throw action.error;
      externalResult = action.data as JsonMap;
    }
  }

  let walletResult: JsonMap | null = null;
  if (walletAmount >= 0.01) {
    const result = await admin.rpc('reverse_driver_wallet_recovery_rpc', {
      p_driver_transfer_id: transfer.id,
      p_amount: walletAmount,
      p_source_key: `refund:${transactionId}:${reference}:wallet-recovery`,
    });
    if (result.error) throw result.error;
    walletResult = result.data as JsonMap;
  }

  return {
    required: externalAmount >= 0.01 || walletAmount >= 0.01,
    provider: 'asaas',
    amount: externalAmount,
    wallet_amount: walletAmount,
    external: externalResult,
    wallet_reversal: walletResult,
  };
}
