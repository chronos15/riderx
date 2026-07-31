import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { refundRideRequestPayment } from '../_shared/payment_refund.ts';
import { cancelAsaasPayment } from '../_shared/asaas.ts';
import {
  mapStripePaymentIntentStatus,
  requireStripeReady,
  stripeApiVersion,
  stripeConfig,
  stripeForm,
  stripeLatestChargeId,
  stripeRequest,
  type StripeCustomer,
  type StripeEphemeralKey,
  type StripePaymentIntent,
} from '../_shared/stripe.ts';

type JsonMap = Record<string, any>;
type TargetContext = {
  target: JsonMap;
  request: JsonMap;
  ride: JsonMap | null;
  requestId: string;
  rideId: string;
  method: string;
  timing: string;
  channel: string;
  amount: number;
  routeChange: JsonMap | null;
  routeChangeId: string;
  paymentPurpose: 'ride_fare' | 'route_adjustment';
};

const VERSION = '10.46.7';
const settledStatuses = ['approved', 'refunded', 'partially_refunded', 'charged_back'];
const transactionFields = [
  'id','user_id','ride_id','ride_request_id','provider','idempotency_key','status',
  'checkout_url','expires_at','provider_preference_id','provider_payment_id',
  'method','amount','payment_timing','payment_channel','created_at','paid_at',
  'pix_qr_code','pix_qr_code_base64','payment_url','status_detail','raw_response',
  'stripe_charge_id','stripe_customer_id','transfer_group','route_change_id','payment_purpose',
].join(',');


function readableError(error: unknown): string {
  if (error instanceof Error && error.message.trim()) return error.message.trim();

  if (error && typeof error === 'object') {
    const value = error as Record<string, unknown>;
    const candidates = [
      value.message,
      value.description,
      value.error_description,
      value.details,
      value.hint,
      value.code,
      value.error,
      value.cause,
    ];

    const messages: string[] = [];
    for (const candidate of candidates) {
      const text = readableErrorValue(candidate);
      if (text && !messages.includes(text)) messages.push(text);
    }
    if (messages.length) return messages.join(' · ');

    try {
      const encoded = JSON.stringify(error);
      if (encoded && encoded !== '{}') return encoded;
    } catch (_) {
      // Continua no fallback seguro abaixo.
    }
  }

  const text = String(error ?? '').trim();
  if (text && !/^\[object\s+object\]$/i.test(text)) return text;
  return 'Não foi possível processar a cobrança complementar.';
}

function readableErrorValue(value: unknown): string {
  if (value == null) return '';
  if (value instanceof Error) return value.message.trim();
  if (typeof value === 'string') {
    const text = value.trim();
    return /^\[object\s+object\]$/i.test(text) ? '' : text;
  }
  if (typeof value === 'number' || typeof value === 'boolean') return String(value);
  if (Array.isArray(value)) {
    return value.map(readableErrorValue).filter(Boolean).filter((item, index, all) => all.indexOf(item) === index).join(' · ');
  }
  if (typeof value === 'object') {
    const nested = value as Record<string, unknown>;
    for (const key of ['message', 'description', 'error_description', 'details', 'hint', 'code']) {
      const text = readableErrorValue(nested[key]);
      if (text) return text;
    }
  }
  return '';
}

function cleanDocument(value: unknown) {
  return String(value ?? '').replace(/\D/g, '');
}

async function profileData(admin: any, userId: string) {
  const result = await admin.from('profiles')
    .select('name,phone,tax_document,tax_document_type')
    .eq('id', userId).maybeSingle();
  if (result.error) throw result.error;
  const document = cleanDocument(result.data?.tax_document);
  if (document.length !== 11 && document.length !== 14) {
    throw new Response(JSON.stringify({
      error: 'Cadastre um CPF ou CNPJ válido em Conta → Dados pessoais antes de pagar.',
    }), { status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }
  return {
    name: String(result.data?.name ?? '').trim() || 'Cliente Rider X',
    phone: String(result.data?.phone ?? '').trim(),
    document,
    documentType: document.length === 14 ? 'CNPJ' : 'CPF',
  };
}

async function ensureStripeCustomer(
  admin: any,
  user: { id: string; email?: string | null },
  profile: Awaited<ReturnType<typeof profileData>>,
) {
  const local = await admin.from('payment_provider_customers')
    .select('provider,provider_customer_id')
    .eq('user_id', user.id).maybeSingle();
  if (local.error) throw local.error;
  const currentId = local.data?.provider === 'stripe' &&
      !String(local.data?.provider_customer_id ?? '').startsWith('migration_required_')
    ? String(local.data.provider_customer_id)
    : '';
  if (currentId) {
    try {
      const customer = await stripeRequest<StripeCustomer>(
        `/v1/customers/${encodeURIComponent(currentId)}`,
      );
      return customer;
    } catch (_) {
      // Recria quando o cliente foi apagado ou pertence a outro ambiente.
    }
  }

  const customer = await stripeRequest<StripeCustomer>(
    '/v1/customers',
    {
      method: 'POST',
      body: stripeForm({
        email: user.email ?? undefined,
        name: profile.name,
        phone: profile.phone || undefined,
        'metadata[user_id]': user.id,
        'metadata[tax_document_type]': profile.documentType,
        'metadata[source]': 'riderx_client_app',
      }),
    },
    `stripe-customer-${user.id}`,
  );
  const saved = await admin.from('payment_provider_customers').upsert({
    user_id: user.id,
    provider: 'stripe',
    provider_customer_id: customer.id,
    updated_at: new Date().toISOString(),
  }, { onConflict: 'user_id' });
  if (saved.error) throw saved.error;
  return customer;
}

async function createEphemeralKey(customerId: string) {
  return stripeRequest<StripeEphemeralKey>(
    '/v1/ephemeral_keys',
    {
      method: 'POST',
      body: stripeForm({ customer: customerId }),
      headers: { 'Stripe-Version': stripeApiVersion() },
    },
    `ephemeral-${customerId}-${Math.floor(Date.now() / 60000)}`,
  );
}


async function notifyDriverRouteChange(target: TargetContext) {
  if (!target.routeChangeId) return;
  const recipients = await rideRecipients(target.rideId || null, target.requestId);
  if (!recipients.driverUserId) return;
  await sendPushToUsers(
    [{ userId: recipients.driverUserId, appType: 'driver' }],
    {
      eventType: 'ride_route_changed',
      kind: 'ride_update',
      title: target.routeChange?.change_type === 'pickup'
        ? 'Ponto de embarque alterado'
        : 'Destino da corrida alterado',
      body: 'A cobrança foi confirmada e a nova rota já está disponível.',
      data: {
        screen: 'active_ride',
        ride_request_id: target.requestId,
        ride_id: target.rideId || null,
        route_change_id: target.routeChangeId,
      },
      idempotencyKey: `ride-route-change:${target.routeChangeId}:payment-applied`,
      channelId: 'ride_updates',
    },
  );
}

async function loadTarget(supabase: any, userId: string, body: JsonMap): Promise<TargetContext> {
  const routeChangeId = String(body.route_change_id ?? '').trim();
  let routeChange: JsonMap | null = null;
  let rideId = String(body.ride_id ?? '').trim();
  let requestId = String(body.ride_request_id ?? '').trim();
  if (routeChangeId) {
    const changeResult = await supabase.from('ride_route_changes').select('*')
      .eq('id', routeChangeId).eq('client_id', userId).maybeSingle();
    if (changeResult.error) throw changeResult.error;
    routeChange = changeResult.data;
    if (!routeChange) {
      throw new Response(JSON.stringify({ error: 'Alteração de rota não encontrada.' }), {
        status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }
    requestId = String(routeChange.ride_request_id ?? '');
    rideId = String(routeChange.ride_id ?? '');
  }
  if (!rideId && !requestId) {
    throw new Response(JSON.stringify({ error: 'Informe a solicitação, a corrida ou o ajuste de rota.' }), {
      status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  let request: JsonMap | null = null;
  let ride: JsonMap | null = null;
  if (requestId) {
    const result = await supabase.from('ride_requests').select('*').eq('id', requestId).maybeSingle();
    if (result.error) throw result.error;
    request = result.data;
    if (rideId) {
      const rideResult = await supabase.from('rides').select('*').eq('id', rideId).maybeSingle();
      if (rideResult.error) throw rideResult.error;
      ride = rideResult.data;
    }
  } else {
    const result = await supabase.from('rides').select('*').eq('id', rideId).maybeSingle();
    if (result.error) throw result.error;
    ride = result.data;
    requestId = String(ride?.ride_request_id ?? '');
    if (requestId) {
      const requestResult = await supabase.from('ride_requests').select('*').eq('id', requestId).maybeSingle();
      if (requestResult.error) throw requestResult.error;
      request = requestResult.data;
    }
  }
  const ownerId = String(request?.client_id ?? ride?.client_id ?? '');
  if (!ownerId || ownerId !== userId) {
    throw new Response(JSON.stringify({ error: 'Pagamento não encontrado para este cliente.' }), {
      status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  const target = routeChange ?? request ?? ride!;
  const method = String(routeChange?.payment_method ?? request?.payment_method ?? ride?.payment_method ?? '').toLowerCase();
  const timing = String(routeChange?.payment_timing ?? request?.payment_timing ?? ride?.payment_timing ?? 'prepaid').toLowerCase();
  const channel = String(routeChange?.payment_channel ?? request?.payment_channel ?? ride?.payment_channel ?? 'online').toLowerCase();
  if (channel !== 'online' || timing !== 'prepaid' || !['pix', 'card'].includes(method)) {
    throw new Response(JSON.stringify({
      error: 'O gateway Stripe é usado somente em pagamentos online pré-pagos por Pix ou cartão.',
    }), { status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }
  const requestedMethod = String(body.method ?? '').trim().toLowerCase();
  if (requestedMethod && requestedMethod !== method) {
    throw new Response(JSON.stringify({ error: 'A forma de pagamento selecionada não corresponde à solicitação.' }), {
      status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  if (routeChange && !['awaiting_payment', 'payment_processing', 'applied'].includes(String(routeChange.status))) {
    throw new Response(JSON.stringify({ error: 'Este ajuste de rota não aceita pagamento.' }), {
      status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  const amount = Number(routeChange?.additional_charge_amount ?? request?.estimated_price ?? ride?.final_price ?? 0);
  if (!Number.isFinite(amount) || amount <= 0) {
    throw new Response(JSON.stringify({ error: 'O pagamento ainda não possui valor válido.' }), {
      status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  if (!rideId) rideId = String(ride?.id ?? '');
  return {
    target,
    request: request!,
    ride,
    requestId,
    rideId,
    method,
    timing,
    channel,
    amount,
    routeChange,
    routeChangeId,
    paymentPurpose: routeChangeId ? 'route_adjustment' : 'ride_fare',
  };
}
async function latestTransaction(admin: any, target: TargetContext) {
  let query = admin.from('payment_transactions')
    .select(transactionFields)
    .eq('ride_request_id', target.requestId)
    .eq('payment_purpose', target.paymentPurpose);
  query = target.routeChangeId
    ? query.eq('route_change_id', target.routeChangeId)
    : query.is('route_change_id', null);
  const result = await query.order('created_at', { ascending: false }).limit(1).maybeSingle();
  if (result.error) throw result.error;
  return result.data as JsonMap | null;
}
async function createTransaction(admin: any, userId: string, target: TargetContext) {
  const id = crypto.randomUUID();
  const transferGroup = `ride_${target.requestId || target.rideId}`;
  const result = await admin.from('payment_transactions').insert({
    id,
    ride_id: target.rideId || null,
    ride_request_id: target.requestId,
    user_id: userId,
    provider: 'stripe',
    method: target.method,
    status: 'pending',
    amount: target.amount.toFixed(2),
    currency: 'BRL',
    payment_timing: 'prepaid',
    payment_channel: 'online',
    confirmation_source: 'gateway',
    payment_purpose: target.paymentPurpose,
    route_change_id: target.routeChangeId || null,
    external_reference: id,
    idempotency_key: target.routeChangeId
      ? `stripe-route-adjustment-${target.routeChangeId}-${id}`
      : `stripe-ride-payment-${target.requestId}-${id}`,
    transfer_group: transferGroup,
    expires_at: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  }).select('*').single();
  if (result.error) throw result.error;
  return result.data as JsonMap;
}

async function applyIntentState(
  admin: any,
  target: TargetContext,
  transaction: JsonMap,
  intent: StripePaymentIntent,
) {
  const expectedCents = Math.round(Number(transaction.amount) * 100);
  if (Number(intent.amount ?? expectedCents) !== expectedCents) {
    throw new Error('O valor devolvido pela Stripe diverge do valor da corrida.');
  }
  const mapped = mapStripePaymentIntentStatus(intent);
  const now = new Date().toISOString();
  const paidAt = mapped.transaction === 'approved' ? (transaction.paid_at ?? now) : null;
  const pix = intent.next_action?.pix_display_qr_code;
  const chargeId = stripeLatestChargeId(intent);
  const txResult = await admin.from('payment_transactions').update({
    provider: 'stripe',
    provider_payment_id: intent.id,
    stripe_charge_id: chargeId,
    stripe_customer_id: typeof intent.customer === 'string' ? intent.customer : intent.customer?.id ?? null,
    transfer_group: intent.transfer_group ?? transaction.transfer_group,
    status: mapped.transaction,
    status_detail: mapped.detail,
    pix_qr_code: pix?.data ?? transaction.pix_qr_code ?? null,
    pix_qr_code_base64: pix?.image_url_png ?? pix?.image_url_svg ?? transaction.pix_qr_code_base64 ?? null,
    payment_url: pix?.hosted_instructions_url ?? null,
    expires_at: pix?.expires_at ? new Date(pix.expires_at * 1000).toISOString() : transaction.expires_at,
    raw_response: intent,
    paid_at: paidAt,
    updated_at: now,
  }).eq('id', transaction.id).select(transactionFields).single();
  if (txResult.error) throw txResult.error;

  if (target.routeChangeId) {
    if (mapped.transaction === 'approved') {
      const activation = await admin.rpc('apply_ride_route_change_rpc', {
        p_route_change_id: target.routeChangeId,
        p_client_id: transaction.user_id,
        p_transaction_id: transaction.id,
        p_provider_refund_ids: [],
      });
      if (activation.error) throw activation.error;
      await notifyDriverRouteChange(target);
      return {
        transaction: txResult.data,
        payment_status: 'paid',
        route_change_status: 'applied',
        route_change: activation.data?.route_change ?? null,
        payment_intent_id: intent.id,
      };
    }
    const changeStatus = mapped.ride === 'failed' ? 'awaiting_payment' : 'payment_processing';
    const routeUpdate = await admin.from('ride_route_changes').update({
      status: changeStatus,
      payment_transaction_id: transaction.id,
      failure_reason: mapped.ride === 'failed'
        ? (intent.last_payment_error?.message ?? 'A cobrança adicional não foi aprovada.')
        : null,
      updated_at: now,
    }).eq('id', target.routeChangeId);
    if (routeUpdate.error) throw routeUpdate.error;
    return {
      transaction: txResult.data,
      payment_status: mapped.ride,
      route_change_status: changeStatus,
      payment_intent_id: intent.id,
    };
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
  const requestUpdate = await admin.from('ride_requests').update(common).eq('id', target.requestId);
  if (requestUpdate.error) throw requestUpdate.error;
  if (target.rideId) {
    const rideUpdate = await admin.from('rides').update(common).eq('id', target.rideId);
    if (rideUpdate.error) throw rideUpdate.error;
  }
  if (mapped.transaction === 'approved') {
    const activation = await admin.rpc('activate_paid_ride_request_rpc', {
      p_ride_request_id: target.requestId,
      p_transaction_id: transaction.id,
    });
    if (activation.error) throw activation.error;
  }
  return { transaction: txResult.data, payment_status: mapped.ride, payment_intent_id: intent.id };
}

async function cancelIntent(transaction: JsonMap) {
  if (!transaction?.provider_payment_id) return;
  if (!['pending', 'in_process'].includes(String(transaction.status))) return;
  try {
    if (transaction.provider === 'asaas') {
      await cancelAsaasPayment(String(transaction.provider_payment_id));
      return;
    }
    if (transaction.provider === 'stripe') {
      await stripeRequest<StripePaymentIntent>(
        `/v1/payment_intents/${encodeURIComponent(String(transaction.provider_payment_id))}/cancel`,
        { method: 'POST', body: '' },
        `cancel-${transaction.id}`,
      );
    }
  } catch (_) {
    // O webhook/sync continua sendo a fonte de verdade.
  }
}

async function createCardIntent(
  admin: any,
  user: { id: string; email?: string | null },
  target: TargetContext,
  transaction: JsonMap,
  profile: Awaited<ReturnType<typeof profileData>>,
) {
  const config = requireStripeReady();
  const customer = await ensureStripeCustomer(admin, user, profile);
  const ephemeralKey = await createEphemeralKey(customer.id);
  if (!ephemeralKey.secret) throw new Error('A Stripe não devolveu a chave temporária do cliente.');
  const intent = await stripeRequest<StripePaymentIntent>(
    '/v1/payment_intents',
    {
      method: 'POST',
      body: stripeForm({
        amount: Math.round(target.amount * 100),
        currency: 'brl',
        customer: customer.id,
        'payment_method_types[0]': 'card',
        setup_future_usage: 'off_session',
        receipt_email: user.email ?? undefined,
        transfer_group: transaction.transfer_group,
        description: target.routeChangeId
          ? `Ajuste de rota Rider X · ${String(target.target.new_destination_address ?? 'Nova rota')}`.slice(0, 180)
          : `Corrida Rider X · ${String(target.target.pickup_address ?? 'Origem')} → ${String(target.target.destination_address ?? 'Destino')}`.slice(0, 180),
        'metadata[transaction_id]': transaction.id,
        'metadata[ride_request_id]': target.requestId,
        'metadata[ride_id]': target.rideId || undefined,
        'metadata[user_id]': user.id,
        'metadata[payment_method]': 'card',
        'metadata[payment_purpose]': target.paymentPurpose,
        'metadata[route_change_id]': target.routeChangeId || undefined,
      }),
    },
    `payment-sheet-${transaction.idempotency_key}`,
  );
  const state = await applyIntentState(admin, target, transaction, intent);
  if (!intent.client_secret) throw new Error('A Stripe não devolveu o client secret do pagamento.');
  return {
    ...state,
    payment_intent_client_secret: intent.client_secret,
    publishable_key: config.publishableKey,
    merchant_country_code: config.merchantCountryCode,
    merchant_display_name: config.merchantDisplayName,
    apple_merchant_id: config.appleMerchantId,
    environment: config.environment,
    customer_id: customer.id,
    customer_ephemeral_key_secret: ephemeralKey.secret,
    customer_email: user.email ?? null,
    backend_version: VERSION,
  };
}

async function createPixIntent(
  admin: any,
  user: { id: string; email?: string | null },
  target: TargetContext,
  transaction: JsonMap,
  profile: Awaited<ReturnType<typeof profileData>>,
) {
  requireStripeReady();
  const customer = await ensureStripeCustomer(admin, user, profile);
  const intent = await stripeRequest<StripePaymentIntent>(
    '/v1/payment_intents',
    {
      method: 'POST',
      body: stripeForm({
        amount: Math.round(target.amount * 100),
        currency: 'brl',
        customer: customer.id,
        'payment_method_types[0]': 'pix',
        'payment_method_data[type]': 'pix',
        'payment_method_data[billing_details][name]': profile.name,
        'payment_method_data[billing_details][email]': user.email ?? undefined,
        'payment_method_data[billing_details][phone]': profile.phone || undefined,
        'payment_method_data[billing_details][tax_id]': profile.document,
        'payment_method_options[pix][expires_after_seconds]': 1800,
        confirm: true,
        transfer_group: transaction.transfer_group,
        description: target.routeChangeId
          ? `Ajuste de rota Rider X · ${String(target.target.new_destination_address ?? 'Nova rota')}`.slice(0, 180)
          : `Corrida Rider X · ${String(target.target.pickup_address ?? 'Origem')} → ${String(target.target.destination_address ?? 'Destino')}`.slice(0, 180),
        'metadata[transaction_id]': transaction.id,
        'metadata[ride_request_id]': target.requestId,
        'metadata[ride_id]': target.rideId || undefined,
        'metadata[user_id]': user.id,
        'metadata[payment_method]': 'pix',
        'metadata[payment_purpose]': target.paymentPurpose,
        'metadata[route_change_id]': target.routeChangeId || undefined,
      }),
    },
    `pix-${transaction.idempotency_key}`,
  );
  return applyIntentState(admin, target, transaction, intent);
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase, user } = await assertUser(req);
    const admin = createAdminClient();
    const body = await req.json().catch(() => ({})) as JsonMap;
    const action = String(body.action ?? (body.method === 'pix' ? 'create_pix' : 'create_stripe_payment_sheet'));

    if (['wallet_config', 'save_card'].includes(action)) {
      return json({ error: 'Os cartões agora são salvos e gerenciados dentro da tela segura da Stripe.' }, 410, corsHeaders);
    }
    if (action === 'delete_card' || action === 'delete_payment_method') {
      const id = String(body.payment_method_id ?? '').trim();
      if (!id) return json({ error: 'Forma de pagamento não informada.' }, 400, corsHeaders);
      const deleted = await admin.rpc('delete_payment_method_local_rpc', {
        p_user_id: user.id,
        p_payment_method_id: id,
      });
      if (deleted.error) throw deleted.error;
      return json({ data: { ...(deleted.data ?? {}), backend_version: VERSION } }, 200, corsHeaders);
    }

    const target = await loadTarget(supabase, user.id, action === 'change_payment_method' ? { ...body, method: undefined } : body);
    let transaction = await latestTransaction(admin, target);
    const currentStatus = target.routeChangeId
      ? (target.routeChange?.status === 'applied' ? 'paid' : String(transaction?.status ?? 'pending'))
      : String(target.request.payment_status ?? target.ride?.payment_status ?? 'pending');
    if (!target.routeChangeId &&
        !['paid', 'approved'].includes(currentStatus) &&
        transaction &&
        ['refunded', 'partially_refunded', 'cancelled', 'failed'].includes(String(transaction.status))) {
      // Uma troca anterior pode deixar uma transação encerrada como a mais
      // recente. Ela não pode bloquear a criação do novo pagamento.
      transaction = null;
    }
    if (action !== 'change_payment_method' &&
        (target.routeChange?.status === 'applied' ||
          (!target.routeChangeId && ['paid', 'approved'].includes(currentStatus)))) {
      return json({ data: { already_paid: true, backend_version: VERSION } }, 200, corsHeaders);
    }

    if (target.routeChangeId && transaction && ['failed', 'cancelled'].includes(String(transaction.status))) {
      transaction = null;
      await admin.from('ride_route_changes').update({
        status: 'awaiting_payment',
        updated_at: new Date().toISOString(),
      }).eq('id', target.routeChangeId);
    }

    if (target.routeChangeId && ['abandon_unpaid_prepayment', 'change_payment_method'].includes(action)) {
      return json({ error: 'Esta operação não é permitida durante um ajuste de rota.' }, 409, corsHeaders);
    }

    if (action === 'abandon_unpaid_prepayment') {
      if (target.request.status !== 'awaiting_payment' || target.rideId) {
        return json({ data: { abandoned: false, already_closed: true, backend_version: VERSION } }, 200, corsHeaders);
      }
      if (transaction) await cancelIntent(transaction);
      const cancelled = await supabase.rpc('cancel_ride_secure_rpc', {
        p_ride_request_id: target.requestId,
        p_ride_id: null,
        p_reason_code: 'changed_mind',
        p_reason_text: 'Pré-pagamento abandonado antes do matching.',
      });
      if (cancelled.error) throw cancelled.error;
      if (transaction) {
        await admin.from('payment_transactions').update({
          status: 'cancelled', status_detail: 'abandoned_before_matching',
          pix_qr_code: null, pix_qr_code_base64: null, payment_url: null,
          updated_at: new Date().toISOString(),
        }).eq('id', transaction.id);
      }
      return json({ data: { abandoned: true, backend_version: VERSION } }, 200, corsHeaders);
    }

    if (action === 'change_payment_method') {
      if (!['awaiting_payment', 'searching'].includes(String(target.request.status)) || target.rideId) {
        return json({ error: 'A forma de pagamento só pode ser alterada antes de um motorista aceitar.' }, 409, corsHeaders);
      }
      const method = String(body.new_method ?? '').toLowerCase();
      const timing = String(body.new_timing ?? '').toLowerCase();
      const channel = String(body.new_channel ?? '').toLowerCase();
      const valid = (channel === 'online' && timing === 'prepaid' && ['pix','card'].includes(method)) ||
        (channel === 'physical' && timing === 'postpaid' && ['pix','card','cash'].includes(method));
      if (!valid) return json({ error: 'Combinação de pagamento inválida.' }, 400, corsHeaders);
      if (method === target.method && timing === target.timing && channel === target.channel) {
        return json({ data: { unchanged: true, requires_payment: channel === 'online', backend_version: VERSION } }, 200, corsHeaders);
      }

      // Primeiro retira a solicitação do matching sob row lock. Assim nenhum
      // motorista consegue aceitar entre o estorno/cancelamento e a troca.
      const prepared = await admin.rpc('prepare_pending_ride_payment_change_rpc', {
        p_ride_request_id: target.requestId,
        p_client_id: user.id,
      });
      if (prepared.error) throw prepared.error;

      let refund: Record<string, unknown> | null = null;
      const paymentWasSettled = ['paid', 'approved'].includes(currentStatus) ||
        String(transaction?.status ?? '') === 'approved';
      if (paymentWasSettled) {
        refund = await refundRideRequestPayment(admin, target.requestId, 0);
        transaction = null;
      } else if (transaction) {
        await cancelIntent(transaction);
      }

      const changed = await admin.rpc('change_pending_ride_payment_rpc', {
        p_ride_request_id: target.requestId,
        p_method: method,
        p_timing: timing,
        p_channel: channel,
        p_cancelled_transaction_id: transaction?.id ?? null,
      });
      if (changed.error) throw changed.error;
      return json({ data: {
        ...(changed.data ?? {}),
        matching_paused: true,
        refund,
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    if (action === 'payment_config') {
      const config = stripeConfig();
      const profile = await profileData(admin, user.id);
      return json({ data: {
        backend_version: VERSION,
        environment: config.environment,
        amount: target.amount,
        method: target.method,
        stripe_available: config.ready,
        identification_number: profile.document,
        identification_type: profile.documentType,
        route_change_id: target.routeChangeId || null,
        payment_purpose: target.paymentPurpose,
      } }, 200, corsHeaders);
    }

    if (action === 'sync') {
      if (!transaction?.provider_payment_id) {
        return json({ data: { payment_status: currentStatus, backend_version: VERSION } }, 200, corsHeaders);
      }
      const intent = await stripeRequest<StripePaymentIntent>(
        `/v1/payment_intents/${encodeURIComponent(String(transaction.provider_payment_id))}`,
      );
      const synced = await applyIntentState(admin, target, transaction, intent);
      return json({ data: { ...synced, backend_version: VERSION } }, 200, corsHeaders);
    }

    if (target.routeChangeId && transaction?.status === 'approved' && target.routeChange?.status !== 'applied') {
      const activation = await admin.rpc('apply_ride_route_change_rpc', {
        p_route_change_id: target.routeChangeId,
        p_client_id: user.id,
        p_transaction_id: transaction.id,
        p_provider_refund_ids: [],
      });
      if (activation.error) throw activation.error;
      await notifyDriverRouteChange(target);
      return json({ data: {
        already_paid: true,
        settled: true,
        payment_status: 'paid',
        route_change_status: 'applied',
        route_change: activation.data?.route_change ?? null,
        transaction,
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    if (transaction && settledStatuses.includes(String(transaction.status))) {
      return json({ data: {
        already_paid: transaction.status === 'approved',
        settled: true,
        transaction,
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    if (transaction?.provider_payment_id && ['pending','in_process'].includes(String(transaction.status))) {
      const intent = await stripeRequest<StripePaymentIntent>(
        `/v1/payment_intents/${encodeURIComponent(String(transaction.provider_payment_id))}`,
      );
      const synced = await applyIntentState(admin, target, transaction, intent);
      if (synced.payment_status === 'paid') {
        return json({ data: { ...synced, already_paid: true, backend_version: VERSION } }, 200, corsHeaders);
      }
      if (target.method === 'pix' && action === 'create_pix') {
        return json({ data: { ...synced, reused: true, backend_version: VERSION } }, 200, corsHeaders);
      }
      await cancelIntent(transaction);
      await admin.from('payment_transactions').update({
        status: 'cancelled', status_detail: 'replaced_payment_intent', updated_at: new Date().toISOString(),
      }).eq('id', transaction.id);
      transaction = null;
    }

    transaction ??= await createTransaction(admin, user.id, target);
    const profile = await profileData(admin, user.id);
    const result = target.method === 'pix'
      ? await createPixIntent(admin, user, target, transaction, profile)
      : await createCardIntent(admin, user, target, transaction, profile);
    return json({ data: result }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    const message = readableError(error);
    console.error(`[RiderX Payments ${VERSION}]`, error);
    return json({
      error: `${message} [backend ${VERSION}]`,
      backend_version: VERSION,
    }, 500, corsHeaders);
  }
});
