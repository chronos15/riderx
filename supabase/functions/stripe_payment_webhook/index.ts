import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import {
  mapStripePaymentIntentStatus,
  stripeConfig,
  stripeLatestChargeId,
  stripeRequest,
  verifyStripeSignature,
  type StripeAccount,
  type StripePaymentIntent,
  type StripeTransfer,
} from '../_shared/stripe.ts';
import {
  persistConnectAccount,
  processPendingDriverTransfers,
} from '../_shared/stripe_connect.ts';

type JsonMap = Record<string, any>;
const VERSION = '10.46.7';


async function notifyDriverRouteChange(transaction: JsonMap) {
  const routeChangeId = String(transaction.route_change_id ?? '');
  if (!routeChangeId) return;
  const recipients = await rideRecipients(
    transaction.ride_id ? String(transaction.ride_id) : null,
    transaction.ride_request_id ? String(transaction.ride_request_id) : null,
  );
  if (!recipients.driverUserId) return;
  await sendPushToUsers(
    [{ userId: recipients.driverUserId, appType: 'driver' }],
    {
      eventType: 'ride_route_changed',
      kind: 'ride_update',
      title: 'Rota da corrida alterada',
      body: 'A cobrança complementar foi confirmada. Atualize a navegação da corrida.',
      data: {
        screen: 'active_ride',
        ride_request_id: transaction.ride_request_id ?? null,
        ride_id: transaction.ride_id ?? null,
        route_change_id: routeChangeId,
      },
      idempotencyKey: `ride-route-change:${routeChangeId}:webhook-applied`,
      channelId: 'ride_updates',
    },
  );
}


async function applyDriverWalletTopup(admin: any, intent: StripePaymentIntent) {
  const topupId = String(intent.metadata?.driver_wallet_topup_id ?? '');
  if (!topupId) throw new Error('PaymentIntent da carteira sem driver_wallet_topup_id.');
  const topupResult = await admin.from('driver_wallet_topups').select('*')
    .eq('id', topupId).single();
  if (topupResult.error) throw topupResult.error;
  const topup = topupResult.data as JsonMap;
  const expectedCents = Math.round(Number(topup.amount ?? 0) * 100);
  if (Number(intent.amount ?? 0) !== expectedCents) {
    throw new Error('Valor recebido da Stripe diverge da regularização da carteira.');
  }

  const mapped = mapStripePaymentIntentStatus(intent);
  const pix = intent.next_action?.pix_display_qr_code;
  const boleto = intent.next_action?.boleto_display_details;
  const status = mapped.transaction === 'approved'
    ? 'paid'
    : mapped.transaction === 'failed'
      ? 'failed'
      : mapped.transaction === 'expired'
        ? 'expired'
        : 'processing';
  const now = new Date().toISOString();
  const update = await admin.from('driver_wallet_topups').update({
    stripe_payment_intent_id: intent.id,
    status,
    status_detail: mapped.detail,
    pix_qr_code: pix?.data ?? topup.pix_qr_code ?? null,
    pix_qr_code_image: pix?.image_url_png ?? pix?.image_url_svg ?? topup.pix_qr_code_image ?? null,
    checkout_url: pix?.hosted_instructions_url ?? topup.checkout_url ?? null,
    boleto_number: boleto?.number ?? topup.boleto_number ?? null,
    boleto_pdf_url: boleto?.pdf ?? topup.boleto_pdf_url ?? null,
    boleto_hosted_url: boleto?.hosted_voucher_url ?? topup.boleto_hosted_url ?? null,
    expires_at: pix?.expires_at
      ? new Date(pix.expires_at * 1000).toISOString()
      : boleto?.expires_at
        ? new Date(boleto.expires_at * 1000).toISOString()
        : topup.expires_at ?? null,
    raw_response: {
      id: intent.id,
      status: intent.status,
      amount: intent.amount,
      amount_received: intent.amount_received ?? 0,
      currency: intent.currency,
      payment_method_types: intent.payment_method_types ?? [],
    },
    updated_at: now,
  }).eq('id', topup.id);
  if (update.error) throw update.error;

  if (mapped.transaction === 'approved') {
    const settlement = await admin.rpc('settle_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_provider_payment_id: intent.id,
      p_paid_amount: Number(intent.amount_received ?? intent.amount ?? 0) / 100,
    });
    if (settlement.error) throw settlement.error;
    if (topup.user_id) {
      await sendPushToUsers(
        [{ userId: String(topup.user_id), appType: 'driver' }],
        {
          eventType: 'driver_wallet_paid',
          kind: 'payment_update',
          title: 'Saldo regularizado',
          body: 'O pagamento foi confirmado e sua carteira foi atualizada.',
          data: { screen: 'driver_wallet', driver_wallet_topup_id: topup.id },
          idempotencyKey: `driver-wallet-topup:${topup.id}:paid`,
          channelId: 'payment_updates',
        },
      );
    }
  }
}

async function applyPaymentIntent(admin: any, intent: StripePaymentIntent) {
  if (intent.metadata?.payment_purpose === 'driver_wallet_topup' || intent.metadata?.driver_wallet_topup_id) {
    await applyDriverWalletTopup(admin, intent);
    return;
  }
  const transactionId = String(intent.metadata?.transaction_id ?? '');
  if (!transactionId) throw new Error('PaymentIntent sem transaction_id.');
  const txResult = await admin.from('payment_transactions').select('*')
    .eq('id', transactionId).eq('provider', 'stripe').single();
  if (txResult.error) throw txResult.error;
  const transaction = txResult.data as JsonMap;
  const expectedCents = Math.round(Number(transaction.amount) * 100);
  if (Number(intent.amount ?? 0) !== expectedCents) {
    throw new Error('Valor recebido da Stripe diverge do valor da corrida.');
  }
  const mapped = mapStripePaymentIntentStatus(intent);
  const now = new Date().toISOString();
  const paidAt = mapped.transaction === 'approved' ? (transaction.paid_at ?? now) : null;
  const pix = intent.next_action?.pix_display_qr_code;
  const chargeId = stripeLatestChargeId(intent);
  const update = await admin.from('payment_transactions').update({
    provider_payment_id: intent.id,
    stripe_charge_id: chargeId,
    stripe_customer_id: typeof intent.customer === 'string' ? intent.customer : intent.customer?.id ?? null,
    transfer_group: intent.transfer_group ?? transaction.transfer_group,
    status: mapped.transaction,
    status_detail: mapped.detail,
    pix_qr_code: pix?.data ?? transaction.pix_qr_code ?? null,
    pix_qr_code_base64: pix?.image_url_png ?? pix?.image_url_svg ?? transaction.pix_qr_code_base64 ?? null,
    payment_url: pix?.hosted_instructions_url ?? transaction.payment_url ?? null,
    expires_at: pix?.expires_at ? new Date(pix.expires_at * 1000).toISOString() : transaction.expires_at,
    raw_response: intent,
    paid_at: paidAt,
    updated_at: now,
  }).eq('id', transaction.id);
  if (update.error) throw update.error;
  if (transaction.payment_purpose === 'route_adjustment' && transaction.route_change_id) {
    if (mapped.transaction === 'approved') {
      const applied = await admin.rpc('apply_ride_route_change_rpc', {
        p_route_change_id: transaction.route_change_id,
        p_client_id: transaction.user_id,
        p_transaction_id: transaction.id,
        p_provider_refund_ids: [],
      });
      if (applied.error) throw applied.error;
      await notifyDriverRouteChange(transaction);
    } else {
      const routeStatus = mapped.ride === 'failed' ? 'awaiting_payment' : 'payment_processing';
      const routeUpdate = await admin.from('ride_route_changes').update({
        status: routeStatus,
        payment_transaction_id: transaction.id,
        failure_reason: mapped.ride === 'failed'
          ? (intent.last_payment_error?.message ?? 'A cobrança adicional não foi aprovada.')
          : null,
        updated_at: now,
      }).eq('id', transaction.route_change_id);
      if (routeUpdate.error) throw routeUpdate.error;
    }
    return;
  }

  const common = {
    payment_status: mapped.ride,
    payment_provider: 'stripe',
    payment_reference: intent.id,
    paid_at: paidAt,
    payment_error: mapped.ride === 'failed'
      ? (intent.last_payment_error?.message ?? 'O pagamento Stripe não foi aprovado.')
      : null,
    updated_at: now,
  };
  if (transaction.ride_request_id) {
    const requestUpdate = await admin.from('ride_requests').update(common)
      .eq('id', transaction.ride_request_id);
    if (requestUpdate.error) throw requestUpdate.error;
  }
  if (transaction.ride_id) {
    const rideUpdate = await admin.from('rides').update(common).eq('id', transaction.ride_id);
    if (rideUpdate.error) throw rideUpdate.error;
  }
  if (mapped.transaction === 'approved' && transaction.ride_request_id) {
    const activation = await admin.rpc('activate_paid_ride_request_rpc', {
      p_ride_request_id: transaction.ride_request_id,
      p_transaction_id: transaction.id,
    });
    if (activation.error) throw activation.error;
  }
}

async function applyAccountUpdated(admin: any, account: StripeAccount) {
  const local = await persistConnectAccount(admin, account);
  if (local.transfers_enabled && local.onboarding_status === 'enabled') {
    await processPendingDriverTransfers(admin, String(local.driver_id));
  }
}

async function applyTransferEvent(admin: any, transfer: StripeTransfer) {
  const rideId = String(transfer.metadata?.ride_id ?? '');
  const query = admin.from('driver_transfers').select('*');
  const localResult = rideId
    ? await query.eq('ride_id', rideId).maybeSingle()
    : await query.eq('stripe_transfer_id', transfer.id).maybeSingle();
  if (localResult.error) throw localResult.error;
  if (!localResult.data) return;
  const amount = Number(transfer.amount ?? 0) / 100;
  const reversedAmount = Number(transfer.amount_reversed ?? 0) / 100;
  const status = transfer.reversed
    ? 'reversed'
    : reversedAmount > 0
      ? 'partially_reversed'
      : 'transferred';
  const update = await admin.from('driver_transfers').update({
    stripe_transfer_id: transfer.id,
    amount: amount.toFixed(2),
    reversed_amount: reversedAmount.toFixed(2),
    status,
    raw_response: transfer,
    transferred_at: localResult.data.transferred_at ?? new Date().toISOString(),
    reversed_at: reversedAmount > 0 ? new Date().toISOString() : null,
    updated_at: new Date().toISOString(),
  }).eq('id', localResult.data.id);
  if (update.error) throw update.error;
}

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405);
  const rawBody = await req.text();
  const signature = req.headers.get('stripe-signature') ?? '';
  const { webhookSecret, connectWebhookSecret } = stripeConfig();
  if (!webhookSecret && !connectWebhookSecret) {
    return json({ error: 'Configure o segredo dos webhooks Stripe.' }, 500);
  }
  const validPlatform = webhookSecret
    ? await verifyStripeSignature(rawBody, signature, webhookSecret)
    : false;
  const validConnect = !validPlatform && connectWebhookSecret
    ? await verifyStripeSignature(rawBody, signature, connectWebhookSecret)
    : false;
  if (!validPlatform && !validConnect) {
    return json({ error: 'Assinatura Stripe inválida.' }, 401);
  }
  let event: JsonMap;
  try { event = JSON.parse(rawBody); } catch (_) { return json({ error: 'Payload inválido.' }, 400); }
  const admin = createAdminClient();
  const eventId = String(event.id ?? '');
  const eventType = String(event.type ?? '');
  const object = (event.data?.object ?? {}) as JsonMap;
  const objectId = String(object.id ?? '');

  const existing = await admin.from('payment_webhook_events').select('id,processed_at')
    .eq('provider', 'stripe').eq('provider_event_id', eventId).maybeSingle();
  if (existing.error) throw existing.error;
  if (existing.data?.processed_at) return json({ received: true, duplicate: true }, 200);
  let row = existing.data;
  if (!row) {
    const inserted = await admin.from('payment_webhook_events').insert({
      provider: 'stripe', provider_event_id: eventId || null,
      provider_payment_id: objectId || null, event_type: eventType || null,
      signature_valid: true, payload: event,
    }).select('id').single();
    if (inserted.error) throw inserted.error;
    row = inserted.data;
  }

  try {
    if (eventType.startsWith('payment_intent.') && objectId) {
      const intent = await stripeRequest<StripePaymentIntent>(
        `/v1/payment_intents/${encodeURIComponent(objectId)}`,
      );
      await applyPaymentIntent(admin, intent);
    } else if (eventType === 'account.updated' && objectId) {
      await applyAccountUpdated(admin, object as StripeAccount);
    } else if (eventType.startsWith('transfer.') && objectId) {
      await applyTransferEvent(admin, object as StripeTransfer);
    }
    if (row?.id) await admin.from('payment_webhook_events').update({
      processed_at: new Date().toISOString(), processing_error: null,
    }).eq('id', row.id);
    return json({ received: true }, 200);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    if (row?.id) await admin.from('payment_webhook_events').update({
      processing_error: message.slice(0, 1000),
    }).eq('id', row.id);
    console.error(`[RiderX Stripe Webhook ${VERSION}]`, message);
    return json({ error: message }, 500);
  }
});
