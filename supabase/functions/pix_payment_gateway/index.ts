import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { settleAsaasRidePayment } from '../_shared/asaas_reconciliation.ts';
import {
  AsaasApiError,
  asaasConfig,
  asaasPaymentState,
  cancelAsaasPayment,
  cleanDocument,
  createAsaasPixCharge,
  ensureAsaasCustomer,
  findAsaasPaymentByExternalReference,
  getAsaasPixQrCode,
  isDefinitiveAsaasFailure,
  retrieveAsaasPayment,
  safeAsaasPayment,
  type AsaasPayment,
} from '../_shared/asaas.ts';

type JsonMap = Record<string, any>;
type Target = {
  request: JsonMap;
  ride: JsonMap | null;
  routeChange: JsonMap | null;
  requestId: string;
  rideId: string;
  routeChangeId: string;
  amount: number;
  purpose: 'ride_fare' | 'route_adjustment';
};

const VERSION = '10.46.7';
const transactionFields = [
  'id','user_id','ride_id','ride_request_id','provider','idempotency_key','status',
  'provider_payment_id','provider_preference_id','provider_customer_id','provider_environment','provider_external_reference',
  'provider_receipt_url','provider_end_to_end_id','provider_status','last_provider_sync_at','reconciliation_error','method','amount','payment_timing','payment_channel','payment_purpose','route_change_id',
  'pix_qr_code','pix_qr_code_base64','payment_url','status_detail',
  'refunded_amount','retained_amount','created_at','updated_at','paid_at','expires_at',
].join(',');
const terminalRetryableStatuses = new Set(['failed', 'cancelled', 'expired']);

function safeTransaction(value: JsonMap | null) {
  if (!value) return null;
  const {
    provider_preference_id: _creationLock,
    provider_customer_id: _providerCustomer,
    raw_response: _rawResponse,
    ...safe
  } = value;
  return safe;
}

function safeIso(value: unknown, fallback: string | null = null) {
  if (!value) return fallback;
  const parsed = new Date(String(value));
  return Number.isFinite(parsed.getTime()) ? parsed.toISOString() : fallback;
}

function readableError(error: unknown) {
  if (error instanceof Error && error.message.trim()) return error.message.trim();
  if (error && typeof error === 'object') {
    const value = error as JsonMap;
    const candidates = [
      value.message, value.description, value.error_description,
      value.details, value.hint, value.error, value.cause,
    ];
    for (const candidate of candidates) {
      if (typeof candidate === 'string' && candidate.trim()) return candidate.trim();
      if (candidate && typeof candidate === 'object') {
        const nested = candidate as JsonMap;
        for (const key of ['message','description','details','hint','code']) {
          if (typeof nested[key] === 'string' && nested[key].trim()) return nested[key].trim();
        }
      }
    }
    try {
      const encoded = JSON.stringify(error);
      if (encoded && encoded !== '{}') return encoded;
    } catch (_) {
      // Continua no fallback abaixo.
    }
  }
  const text = String(error ?? '').trim();
  return text && !/^\[object\s+object\]$/i.test(text)
    ? text
    : 'Não foi possível gerar o Pix no Asaas.';
}

async function loadQrWithRetry(paymentId: string, attempts = 4) {
  let lastError: unknown = null;
  for (let attempt = 0; attempt < attempts; attempt += 1) {
    try {
      const qr = await getAsaasPixQrCode(paymentId);
      const payload = String(qr.payload ?? '').trim();
      const encodedImage = String(qr.encodedImage ?? '').trim();
      if (payload || encodedImage) return qr;
      lastError = new Error('O Asaas criou a cobrança, mas ainda não disponibilizou o QR Code.');
    } catch (error) {
      lastError = error;
    }
    if (attempt < attempts - 1) {
      await new Promise((resolve) => setTimeout(resolve, 300 * (attempt + 1)));
    }
  }
  throw lastError ?? new Error('O Asaas não devolveu o QR Code Pix.');
}

async function hydrateTransactionQr(
  admin: any,
  transaction: JsonMap,
  payment: AsaasPayment,
) {
  if (String(transaction.pix_qr_code ?? '').trim() ||
      String(transaction.pix_qr_code_base64 ?? '').trim()) {
    return transaction;
  }
  const status = String(payment.status ?? '').toUpperCase();
  if (['RECEIVED','RECEIVED_IN_CASH','REFUNDED','PARTIALLY_REFUNDED','DELETED','CANCELLED'].includes(status)) {
    return transaction;
  }
  const qr = await loadQrWithRetry(payment.id);
  const updated = await admin.from('payment_transactions').update({
    pix_qr_code: String(qr.payload ?? '').trim() || null,
    pix_qr_code_base64: String(qr.encodedImage ?? '').trim() || null,
    expires_at: safeIso(qr.expirationDate, transaction.expires_at || null),
    payment_url: payment.invoiceUrl || transaction.payment_url || null,
    updated_at: new Date().toISOString(),
  }).eq('id', transaction.id).select(transactionFields).single();
  if (updated.error) throw updated.error;
  return updated.data as JsonMap;
}

async function proxyStripe(req: Request, body: JsonMap) {
  const url = `${Deno.env.get('SUPABASE_URL')}/functions/v1/create_payment_checkout`;
  const response = await fetch(url, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'authorization': req.headers.get('authorization') || '',
      'apikey': req.headers.get('apikey') || Deno.env.get('SUPABASE_ANON_KEY') || '',
    },
    body: JSON.stringify(body),
  });
  return new Response(await response.text(), {
    status: response.status,
    headers: { ...corsHeaders, 'content-type': 'application/json' },
  });
}

function saoPauloDate(days = 0) {
  const date = new Date(Date.now() + days * 86400000);
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'America/Sao_Paulo', year: 'numeric', month: '2-digit', day: '2-digit',
  }).formatToParts(date);
  const value = Object.fromEntries(parts.map((part) => [part.type, part.value]));
  return `${value.year}-${value.month}-${value.day}`;
}

async function loadTarget(supabase: any, userId: string, body: JsonMap): Promise<Target> {
  const routeChangeId = String(body.route_change_id ?? '').trim();
  let routeChange: JsonMap | null = null;
  let rideId = String(body.ride_id ?? '').trim();
  let requestId = String(body.ride_request_id ?? '').trim();
  if (routeChangeId) {
    const result = await supabase.from('ride_route_changes').select('*')
      .eq('id', routeChangeId).eq('client_id', userId).maybeSingle();
    if (result.error) throw result.error;
    routeChange = result.data;
    if (!routeChange) throw new Error('Alteração de rota não encontrada.');
    requestId = String(routeChange.ride_request_id ?? '');
    rideId = String(routeChange.ride_id ?? '');
  }
  if (!rideId && !requestId) throw new Error('Informe a corrida ou solicitação.');

  let request: JsonMap | null = null;
  let ride: JsonMap | null = null;
  if (requestId) {
    const result = await supabase.from('ride_requests').select('*').eq('id', requestId).maybeSingle();
    if (result.error) throw result.error;
    request = result.data;
  }
  if (rideId) {
    const result = await supabase.from('rides').select('*').eq('id', rideId).maybeSingle();
    if (result.error) throw result.error;
    ride = result.data;
    requestId ||= String(ride?.ride_request_id ?? '');
  }
  if (!request && requestId) {
    const result = await supabase.from('ride_requests').select('*').eq('id', requestId).maybeSingle();
    if (result.error) throw result.error;
    request = result.data;
  }
  if (!request || String(request.client_id ?? ride?.client_id ?? '') !== userId) {
    throw new Error('Pagamento não encontrado para este cliente.');
  }
  const method = String(routeChange?.payment_method ?? request.payment_method ?? ride?.payment_method ?? '').toLowerCase();
  const timing = String(routeChange?.payment_timing ?? request.payment_timing ?? ride?.payment_timing ?? '').toLowerCase();
  const channel = String(routeChange?.payment_channel ?? request.payment_channel ?? ride?.payment_channel ?? '').toLowerCase();
  if (method !== 'pix' || timing !== 'prepaid' || channel !== 'online') {
    throw new Error('Esta operação aceita somente Pix online pré-pago.');
  }
  const amount = Number(routeChange?.additional_charge_amount ?? request.estimated_price ?? ride?.final_price ?? 0);
  if (!Number.isFinite(amount) || amount < 0.5) throw new Error('O Pix precisa ter valor mínimo de R$ 0,50.');
  return {
    request, ride, routeChange, requestId, rideId, routeChangeId, amount,
    purpose: routeChangeId ? 'route_adjustment' : 'ride_fare',
  };
}

async function profile(admin: any, userId: string) {
  const result = await admin.from('profiles').select('name,phone,tax_document,tax_document_type')
    .eq('id', userId).maybeSingle();
  if (result.error) throw result.error;
  const data = result.data ?? {};
  const document = cleanDocument(data.tax_document);
  if (![11, 14].includes(document.length)) {
    throw new Error('Cadastre um CPF ou CNPJ válido em Conta → Dados pessoais antes de pagar.');
  }
  return { ...data, tax_document: document };
}

async function latestForTarget(admin: any, target: Target, provider?: 'stripe' | 'asaas') {
  let query = admin.from('payment_transactions').select(transactionFields)
    .eq('ride_request_id', target.requestId)
    .eq('payment_purpose', target.purpose);
  if (provider) query = query.eq('provider', provider);
  query = target.routeChangeId
    ? query.eq('route_change_id', target.routeChangeId)
    : query.is('route_change_id', null);
  const result = await query.order('created_at', { ascending: false }).limit(1).maybeSingle();
  if (result.error) throw result.error;
  return result.data as JsonMap | null;
}

async function originalRideProvider(admin: any, target: Target) {
  if (!target.routeChangeId) return null;
  let query = admin.from('payment_transactions').select('provider,status,created_at')
    .eq('ride_request_id', target.requestId)
    .eq('payment_purpose', 'ride_fare')
    .is('route_change_id', null)
    .in('provider', ['stripe', 'asaas'])
    .in('status', ['approved', 'partially_refunded', 'refund_pending']);
  const result = await query.order('created_at', { ascending: true }).limit(1).maybeSingle();
  if (result.error) throw result.error;
  return result.data?.provider === 'asaas' ? 'asaas' : result.data?.provider === 'stripe' ? 'stripe' : null;
}

async function resolveProvider(admin: any, target: Target, configured: string) {
  const existing = await latestForTarget(admin, target);
  if (existing && (!terminalRetryableStatuses.has(String(existing.status)) || existing.provider_payment_id)) {
    return { provider: String(existing.provider), existing };
  }
  // Diferenças da mesma corrida ficam no gateway que recebeu a tarifa original.
  const rideProvider = await originalRideProvider(admin, target);
  return { provider: rideProvider || configured, existing };
}

async function createTransaction(admin: any, userId: string, target: Target) {
  const externalReference = target.routeChangeId
    ? `route-change:${target.routeChangeId}`
    : `ride-request:${target.requestId}`;
  const result = await admin.from('payment_transactions').insert({
    user_id: userId,
    ride_id: target.rideId || null,
    ride_request_id: target.requestId,
    route_change_id: target.routeChangeId || null,
    provider: 'asaas',
    provider_environment: asaasConfig().environment,
    external_reference: externalReference,
    provider_external_reference: externalReference,
    idempotency_key: `asaas:${externalReference}`,
    status: 'pending',
    method: 'pix',
    amount: target.amount.toFixed(2),
    payment_timing: 'prepaid',
    payment_channel: 'online',
    payment_purpose: target.purpose,
    transfer_group: `ride_${target.requestId}`,
  }).select(transactionFields).single();
  if (result.error) {
    if (String(result.error.code ?? '') !== '23505') throw result.error;
    const concurrent = await latestForTarget(admin, target, 'asaas');
    if (!concurrent) throw result.error;
    return concurrent;
  }
  return result.data as JsonMap;
}

async function applyPayment(admin: any, _target: Target, transaction: JsonMap, payment: AsaasPayment) {
  const updated = await settleAsaasRidePayment(admin, transaction, payment);
  const mapped = asaasPaymentState(payment.status);
  return {
    transaction: safeTransaction(updated),
    payment_status: updated.status === 'approved' ? 'paid' : mapped.ride,
    settled: ['approved', 'partially_refunded', 'refunded', 'charged_back'].includes(String(updated.status)),
  };
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? 'create_pix').trim().toLowerCase();
    if (!['create_pix', 'sync', 'payment_config', 'abandon_unpaid_prepayment'].includes(action)) {
      return json({ error: 'Ação Pix inválida.' }, 400, corsHeaders);
    }
    const admin = createAdminClient();
    const target = await loadTarget(supabase, user.id, body);
    const settings = await admin.from('platform_operation_settings')
      .select('pix_online_provider,asaas_pix_enabled').eq('id', 1).single();
    if (settings.error) throw settings.error;

    const resolved = await resolveProvider(
      admin,
      target,
      String(settings.data.pix_online_provider ?? 'stripe'),
    );
    if (resolved.provider === 'stripe') {
      return proxyStripe(req, { ...body, method: 'pix', action });
    }
    if (resolved.provider !== 'asaas' || settings.data.asaas_pix_enabled !== true) {
      throw new Error('O Pix Asaas ainda não está habilitado no painel administrativo.');
    }
    if (!asaasConfig().ready) throw new Error('O Asaas foi selecionado, mas ASAAS_API_KEY não está configurada.');

    let transaction = resolved.existing?.provider === 'asaas'
      ? resolved.existing
      : await latestForTarget(admin, target, 'asaas');

    if (action === 'payment_config') {
      return json({ data: {
        backend_version: VERSION,
        provider: 'asaas', environment: asaasConfig().environment,
        amount: target.amount, method: 'pix', asaas_available: true,
        route_change_id: target.routeChangeId || null,
        payment_purpose: target.purpose,
        transaction: safeTransaction(transaction),
      } }, 200, corsHeaders);
    }

    if (action === 'abandon_unpaid_prepayment') {
      if (target.routeChangeId) {
        return json({ error: 'Esta operação não é permitida durante um ajuste de rota.' }, 409, corsHeaders);
      }
      if (String(target.request.status ?? '') !== 'awaiting_payment' || target.rideId) {
        return json({ data: {
          abandoned: false,
          already_closed: true,
          provider: 'asaas',
          backend_version: VERSION,
        } }, 200, corsHeaders);
      }
      if (transaction?.provider_payment_id &&
          !['approved','refunded','partially_refunded'].includes(String(transaction.status))) {
        await cancelAsaasPayment(String(transaction.provider_payment_id));
      }
      const cancelled = await supabase.rpc('cancel_ride_secure_rpc', {
        p_ride_request_id: target.requestId,
        p_ride_id: null,
        p_reason_code: 'changed_mind',
        p_reason_text: 'Pré-pagamento Pix Asaas abandonado antes do matching.',
      });
      if (cancelled.error) throw cancelled.error;
      if (transaction) {
        const updated = await admin.from('payment_transactions').update({
          status: 'cancelled',
          status_detail: 'abandoned_before_matching',
          pix_qr_code: null,
          pix_qr_code_base64: null,
          payment_url: null,
          updated_at: new Date().toISOString(),
        }).eq('id', transaction.id);
        if (updated.error) throw updated.error;
      }
      return json({ data: {
        abandoned: true,
        provider: 'asaas',
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    if (transaction?.provider_payment_id) {
      const payment = await retrieveAsaasPayment(String(transaction.provider_payment_id));
      transaction = await hydrateTransactionQr(admin, transaction, payment);
      const synced = await applyPayment(admin, target, transaction, payment);
      const localStatus = String((synced.transaction as JsonMap)?.status ?? 'pending');
      if (action === 'sync' || synced.settled || ['pending','in_process','approved','refund_pending','partially_refunded'].includes(localStatus)) {
        return json({ data: { ...synced, reused: true, provider: 'asaas', backend_version: VERSION } }, 200, corsHeaders);
      }
      // Cobrança definitivamente expirada/cancelada: libera uma nova tentativa
      // mantendo a mesma transação e referência idempotente local.
      const reset = await admin.from('payment_transactions').update({
        provider_payment_id: null, provider_preference_id: null,
        pix_qr_code: null, pix_qr_code_base64: null, payment_url: null,
        expires_at: null, status: 'pending', status_detail: 'retry_requested',
        updated_at: new Date().toISOString(),
      }).eq('id', transaction.id).select(transactionFields).single();
      if (reset.error) throw reset.error;
      transaction = reset.data;
    }
    if (action === 'sync') {
      return json({ data: {
        payment_status: target.request.payment_status ?? 'pending',
        transaction: safeTransaction(transaction), provider: 'asaas', backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    transaction ??= await createTransaction(admin, user.id, target);
    const externalReference = String(transaction.provider_external_reference);

    // Recupera criação cuja resposta foi perdida antes de tentar outra cobrança.
    const recovered = await findAsaasPaymentByExternalReference(externalReference);
    if (recovered && !['DELETED','CANCELLED','OVERDUE','REFUNDED'].includes(String(recovered.status ?? '').toUpperCase())) {
      const recoveredQr = await loadQrWithRetry(recovered.id);
      const linked = await admin.from('payment_transactions').update({
        provider_payment_id: recovered.id,
        provider_preference_id: null,
        status: 'in_process',
        status_detail: String(recovered.status ?? 'PENDING').toLowerCase(),
        provider_status: String(recovered.status ?? 'PENDING').toUpperCase(),
        last_provider_sync_at: new Date().toISOString(),
        reconciliation_error: null,
        provider_receipt_url: recovered.transactionReceiptUrl || recovered.invoiceUrl || null,
        payment_url: recovered.invoiceUrl || null,
        pix_qr_code: String(recoveredQr.payload ?? transaction.pix_qr_code ?? '') || null,
        pix_qr_code_base64: String(recoveredQr.encodedImage ?? transaction.pix_qr_code_base64 ?? '') || null,
        expires_at: safeIso(recoveredQr.expirationDate, transaction.expires_at || null),
        raw_response: safeAsaasPayment(recovered),
        updated_at: new Date().toISOString(),
      }).eq('id', transaction.id).select(transactionFields).single();
      if (linked.error) throw linked.error;
      const synced = await applyPayment(admin, target, linked.data, recovered);
      return json({ data: { ...synced, recovered: true, provider: 'asaas', backend_version: VERSION } }, 200, corsHeaders);
    }

    const attemptToken = crypto.randomUUID();
    const staleBefore = new Date(Date.now() - 2 * 60 * 1000).toISOString();
    if (transaction.provider_preference_id && String(transaction.updated_at ?? '') < staleBefore) {
      await admin.from('payment_transactions').update({ provider_preference_id: null })
        .eq('id', transaction.id).eq('provider_preference_id', transaction.provider_preference_id);
    }
    const claimed = await admin.from('payment_transactions').update({
      provider_preference_id: attemptToken,
      status_detail: 'creating_asaas_pix',
      updated_at: new Date().toISOString(),
    }).eq('id', transaction.id).is('provider_payment_id', null).is('provider_preference_id', null)
      .select(transactionFields).maybeSingle();
    if (claimed.error) throw claimed.error;
    if (!claimed.data) {
      const current = await latestForTarget(admin, target, 'asaas');
      return json({ data: {
        transaction: safeTransaction(current), provider: 'asaas', payment_status: 'pending',
        creation_in_progress: true, backend_version: VERSION,
      } }, 202, corsHeaders);
    }
    transaction = claimed.data;

    const userProfile = await profile(admin, user.id);
    const customer = await ensureAsaasCustomer(admin, user, userProfile);
    let charge;
    try {
      charge = await createAsaasPixCharge({
        customerId: String(customer.id),
        value: target.amount,
        externalReference,
        description: target.routeChangeId
          ? `Diferença de rota Rider X ${target.routeChangeId}`
          : `Corrida Rider X ${target.requestId}`,
        dueDate: saoPauloDate(0),
      });
    } catch (error) {
      if (isDefinitiveAsaasFailure(error)) {
        await admin.from('payment_transactions').update({
          provider_preference_id: null,
          status: 'failed',
          status_detail: error instanceof Error ? error.message.slice(0, 500) : 'asaas_rejected',
          reconciliation_error: error instanceof Error ? error.message.slice(0, 1000) : 'asaas_rejected',
          last_provider_sync_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        }).eq('id', transaction.id).eq('provider_preference_id', attemptToken);
      }
      // Em timeout/erro incerto, o lock permanece por dois minutos; a próxima
      // tentativa consulta externalReference antes de criar outra cobrança.
      throw error;
    }
    const chargeQrPayload = String(charge.qr.payload ?? '').trim();
    const chargeQrImage = String(charge.qr.encodedImage ?? '').trim();
    if (!chargeQrPayload && !chargeQrImage) {
      throw new Error('O Asaas criou a cobrança, mas não devolveu o QR Code Pix. Tente novamente.');
    }
    const saved = await admin.from('payment_transactions').update({
      provider_payment_id: charge.payment.id,
      provider_preference_id: null,
      provider_customer_id: String(customer.id),
      provider_environment: asaasConfig().environment,
      status: 'in_process',
      status_detail: String(charge.payment.status ?? 'PENDING').toLowerCase(),
      provider_status: String(charge.payment.status ?? 'PENDING').toUpperCase(),
      last_provider_sync_at: new Date().toISOString(),
      reconciliation_error: null,
      pix_qr_code: chargeQrPayload || null,
      pix_qr_code_base64: chargeQrImage || null,
      payment_url: charge.payment.invoiceUrl || null,
      expires_at: safeIso(charge.qr.expirationDate),
      raw_response: { payment: safeAsaasPayment(charge.payment) },
      updated_at: new Date().toISOString(),
    }).eq('id', transaction.id).eq('provider_preference_id', attemptToken)
      .select(transactionFields).single();
    if (saved.error) throw saved.error;
    return json({ data: {
      transaction: safeTransaction(saved.data),
      provider: 'asaas', environment: asaasConfig().environment,
      payment_status: 'pending', backend_version: VERSION,
    } }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    const message = readableError(error);
    const status = error instanceof AsaasApiError
      ? (error.status >= 400 && error.status < 500 ? 422 : 503)
      : /ASAAS_API_KEY|não está habilitado|não configurad/i.test(message)
        ? 503
        : 500;
    console.error(`[RiderX Pix Gateway ${VERSION}]`, error);
    return json({
      error: `${message} [backend ${VERSION}]`,
      backend_version: VERSION,
      provider: 'asaas',
    }, status, corsHeaders);
  }
});
