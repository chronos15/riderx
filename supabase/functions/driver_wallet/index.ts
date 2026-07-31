import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import {
  asaasConfig,
  createAsaasPixCharge,
  ensureAsaasCustomer,
  findAsaasPaymentByExternalReference,
  getAsaasPixQrCode,
  isDefinitiveAsaasFailure,
  retrieveAsaasPayment,
  safeAsaasPayment,
  type AsaasPayment,
} from '../_shared/asaas.ts';
import { settleAsaasWalletTopup } from '../_shared/asaas_reconciliation.ts';
import {
  mapStripePaymentIntentStatus,
  requireStripeConfig,
  requireStripeReady,
  stripeConfig,
  stripeForm,
  stripeRequest,
  type StripeCheckoutSession,
  type StripePaymentIntent,
} from '../_shared/stripe.ts';

type JsonMap = Record<string, any>;
const VERSION = '10.46.7';



type StripeBalance = {
  available?: Array<{ amount?: number | null; currency?: string | null }> | null;
  pending?: Array<{ amount?: number | null; currency?: string | null }> | null;
};

type StripeTransferReversal = {
  id: string;
  amount?: number | null;
  currency?: string | null;
  transfer?: string | null;
  metadata?: Record<string, string> | null;
};

function safeTopup(value: JsonMap) {
  const {
    raw_response: _rawResponse,
    provider_creation_token: _providerCreationToken,
    provider_creation_started_at: _providerCreationStartedAt,
    ...safe
  } = value;
  return safe;
}

function paymentSheetPayload(intent: StripePaymentIntent) {
  const config = requireStripeReady();
  if (!intent.client_secret) {
    throw new Error('A Stripe não devolveu o segredo seguro do pagamento por cartão.');
  }
  return {
    publishable_key: config.publishableKey,
    payment_intent_client_secret: intent.client_secret,
    merchant_display_name: config.merchantDisplayName,
    merchant_country_code: config.merchantCountryCode,
    apple_merchant_id: config.appleMerchantId || null,
    environment: config.environment,
  };
}

async function stripeConnectContext(admin: any, driverId: string) {
  const result = await admin.from('driver_connect_accounts')
    .select('id,driver_id,stripe_account_id,onboarding_status,transfers_enabled,payouts_enabled')
    .eq('driver_id', driverId).eq('provider', 'stripe').maybeSingle();
  if (result.error) throw result.error;
  const connect = result.data as JsonMap | null;
  if (!connect?.stripe_account_id || connect.transfers_enabled !== true || connect.onboarding_status !== 'enabled') {
    throw new Error('Conclua a configuração da conta Stripe antes de usar o saldo digital.');
  }
  return connect;
}

function brlAmount(items: StripeBalance['available']) {
  return Math.max(0, Number((items ?? []).find((item) => String(item.currency ?? '').toLowerCase() === 'brl')?.amount ?? 0) / 100);
}

async function stripeBalanceAvailability(admin: any, driverId: string) {
  const connect = await stripeConnectContext(admin, driverId);
  const balance = await stripeRequest<StripeBalance>('/v1/balance', {
    headers: { 'Stripe-Account': String(connect.stripe_account_id) },
  });
  const transfers = await admin.from('driver_transfers')
    .select('id,amount,reversed_amount,status,stripe_transfer_id,transferred_at,created_at')
    .eq('driver_id', driverId)
    .eq('provider', 'stripe')
    .not('stripe_transfer_id', 'is', null)
    .in('status', ['transferred', 'partially_reversed'])
    .order('transferred_at', { ascending: false, nullsFirst: false })
    .limit(500);
  if (transfers.error) throw transfers.error;
  const reversible = (transfers.data ?? []).reduce((sum: number, item: JsonMap) => {
    return sum + Math.max(0, Number(item.amount ?? 0) - Number(item.reversed_amount ?? 0));
  }, 0);
  const available = brlAmount(balance.available);
  return {
    connect,
    remote_available: Math.round(available * 100) / 100,
    reversible_available: Math.round(reversible * 100) / 100,
    usable_available: Math.round(Math.min(available, reversible) * 100) / 100,
    pending: Math.round(brlAmount(balance.pending) * 100) / 100,
    transfers: transfers.data ?? [],
  };
}

function cleanDocument(value: unknown) {
  return String(value ?? '').replace(/\D/g, '');
}

function amountValue(value: unknown) {
  const parsed = Number(String(value ?? '').replace(',', '.'));
  if (!Number.isFinite(parsed)) return 0;
  return Math.round(parsed * 100) / 100;
}

function topupReturnUrl(result: 'success' | 'cancel') {
  const supabaseUrl = Deno.env.get('SUPABASE_URL')?.replace(/\/$/, '') ?? '';
  const publicUrl = Deno.env.get('RIDERX_PUBLIC_URL')?.replace(/\/$/, '') ?? '';
  if (publicUrl) return `${publicUrl}/driver-wallet?result=${result}`;
  return `${supabaseUrl}/functions/v1/driver_wallet_return?result=${result}`;
}

async function driverContext(admin: any, user: { id: string; email?: string | null }) {
  const driverResult = await admin.from('drivers')
    .select('id,user_id,approval_status,document_number')
    .eq('user_id', user.id)
    .maybeSingle();
  if (driverResult.error) throw driverResult.error;
  if (!driverResult.data) throw new Error('Cadastro de motorista não encontrado.');

  const profileResult = await admin.from('profiles')
    .select('name,phone,tax_document,tax_document_type')
    .eq('id', user.id)
    .maybeSingle();
  if (profileResult.error) throw profileResult.error;
  const profile = (profileResult.data ?? {}) as JsonMap;
  const profileDocument = cleanDocument(profile.tax_document);
  const driverDocument = cleanDocument(driverResult.data.document_number);
  let document = profileDocument || driverDocument;

  if (document) {
    const validation = await admin.rpc('is_valid_tax_document', { p_value: document });
    if (validation.error) throw validation.error;
    if (validation.data !== true) document = '';
  }

  if (!profileDocument && document) {
    const backfill = await admin.from('profiles').update({
      tax_document: document,
      updated_at: new Date().toISOString(),
    }).eq('id', user.id);
    if (backfill.error) {
      if (String(backfill.error.code ?? '') === '23505') {
        // Compatibilidade imediata com bancos que ainda possuem o índice global
        // antigo. A carteira usa o documento válido de drivers.document_number e
        // a migration 044 conclui a sincronização por papel.
        console.warn(`[RiderX Driver Wallet ${VERSION}] CPF/CNPJ já presente em outro papel; usando documento do motorista sem bloquear a carteira.`);
      } else {
        throw new Error(`Não foi possível sincronizar o CPF/CNPJ do motorista: ${backfill.error.message}`);
      }
    }
  }

  return {
    driver: driverResult.data as JsonMap,
    profile: {
      name: String(profile.name ?? 'Motorista Rider X').trim(),
      phone: String(profile.phone ?? '').trim(),
      document,
      email: user.email ?? null,
    },
  };
}

function saoPauloDate(days = 0) {
  const date = new Date(Date.now() + days * 86400000);
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'America/Sao_Paulo', year: 'numeric', month: '2-digit', day: '2-digit',
  }).formatToParts(date);
  const value = Object.fromEntries(parts.map((part) => [part.type, part.value]));
  return `${value.year}-${value.month}-${value.day}`;
}

async function updateTopupFromAsaas(admin: any, topup: JsonMap, payment: AsaasPayment) {
  const row = await settleAsaasWalletTopup(admin, topup, payment);
  const { raw_response: _rawResponse, ...safeRow } = row;
  return safeRow;
}

async function createAsaasPixTopup(
  admin: any,
  user: { id: string; email?: string | null },
  topup: JsonMap,
  context: Awaited<ReturnType<typeof driverContext>>,
) {
  if (!asaasConfig().ready) throw new Error('ASAAS_API_KEY não configurada no backend.');
  const externalReference = `driver-wallet:${topup.id}`;
  const recovered = await findAsaasPaymentByExternalReference(externalReference);
  if (recovered && !['DELETED','CANCELLED','OVERDUE','REFUNDED'].includes(String(recovered.status ?? '').toUpperCase())) {
    const qr = await getAsaasPixQrCode(recovered.id).catch(() => ({}));
    const update = await admin.from('driver_wallet_topups').update({
      provider: 'asaas', asaas_payment_id: recovered.id,
      provider_environment: asaasConfig().environment,
      provider_creation_token: null, provider_creation_started_at: null,
      checkout_url: recovered.invoiceUrl ?? null,
      pix_qr_code: String(qr.payload ?? '') || null,
      pix_qr_code_image: String(qr.encodedImage ?? '') || null,
      expires_at: qr.expirationDate ? new Date(qr.expirationDate).toISOString() : null,
      status: 'processing', status_detail: String(recovered.status ?? 'PENDING').toLowerCase(),
      provider_status: String(recovered.status ?? 'PENDING').toUpperCase(),
      last_provider_sync_at: new Date().toISOString(), reconciliation_error: null,
      raw_response: safeAsaasPayment(recovered), updated_at: new Date().toISOString(),
    }).eq('id', topup.id).select('*').single();
    if (update.error) throw update.error;
    return updateTopupFromAsaas(admin, update.data, recovered);
  }

  const token = crypto.randomUUID();
  const staleBefore = new Date(Date.now() - 2 * 60 * 1000).toISOString();
  if (topup.provider_creation_token && String(topup.provider_creation_started_at ?? '') < staleBefore) {
    await admin.from('driver_wallet_topups').update({
      provider_creation_token: null, provider_creation_started_at: null,
    }).eq('id', topup.id).eq('provider_creation_token', topup.provider_creation_token);
  }
  const claim = await admin.from('driver_wallet_topups').update({
    provider_creation_token: token,
    provider_creation_started_at: new Date().toISOString(),
    status_detail: 'creating_asaas_pix', updated_at: new Date().toISOString(),
  }).eq('id', topup.id).is('asaas_payment_id', null).is('provider_creation_token', null)
    .select('*').maybeSingle();
  if (claim.error) throw claim.error;
  if (!claim.data) {
    const current = await admin.from('driver_wallet_topups').select('*').eq('id', topup.id).single();
    if (current.error) throw current.error;
    const { raw_response: _rawResponse, ...safeCurrent } = current.data as JsonMap;
    return safeCurrent;
  }
  topup = claim.data;

  const customer = await ensureAsaasCustomer(admin, user, {
    name: context.profile.name, phone: context.profile.phone,
    tax_document: context.profile.document,
  });
  let charge;
  try {
    charge = await createAsaasPixCharge({
      customerId: String(customer.id), value: Number(topup.amount), externalReference,
      description: 'Regularização da carteira Rider X', dueDate: saoPauloDate(0),
    });
  } catch (error) {
    if (isDefinitiveAsaasFailure(error)) {
      await admin.from('driver_wallet_topups').update({
        provider_creation_token: null, provider_creation_started_at: null,
        status: 'failed', status_detail: error instanceof Error ? error.message.slice(0, 500) : 'asaas_rejected',
        reconciliation_error: error instanceof Error ? error.message.slice(0, 1000) : 'asaas_rejected',
        last_provider_sync_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      }).eq('id', topup.id).eq('provider_creation_token', token);
    }
    throw error;
  }
  const expiresAt = charge.qr.expirationDate ? new Date(charge.qr.expirationDate).toISOString() : null;
  const update = await admin.from('driver_wallet_topups').update({
    provider: 'asaas', asaas_payment_id: charge.payment.id,
    provider_customer_id: String(customer.id), provider_environment: asaasConfig().environment,
    provider_creation_token: null, provider_creation_started_at: null,
    checkout_url: charge.payment.invoiceUrl ?? null,
    pix_qr_code: String(charge.qr.payload ?? '') || null,
    pix_qr_code_image: String(charge.qr.encodedImage ?? '') || null,
    expires_at: expiresAt, status: 'processing',
    status_detail: String(charge.payment.status ?? 'PENDING').toLowerCase(),
    provider_status: String(charge.payment.status ?? 'PENDING').toUpperCase(),
    last_provider_sync_at: new Date().toISOString(), reconciliation_error: null,
    raw_response: safeAsaasPayment(charge.payment), updated_at: new Date().toISOString(),
  }).eq('id', topup.id).eq('provider_creation_token', token).select('*').single();
  if (update.error) throw update.error;
  const row = update.data as JsonMap;
  const { raw_response: _rawResponse, ...safeRow } = row;
  return safeRow;
}

async function updateTopupFromIntent(admin: any, topup: JsonMap, intent: StripePaymentIntent) {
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
    updated_at: new Date().toISOString(),
  }).eq('id', topup.id).select('*').single();
  if (update.error) throw update.error;

  if (mapped.transaction === 'approved') {
    const settlement = await admin.rpc('settle_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_provider_payment_id: intent.id,
      p_paid_amount: Number(intent.amount_received ?? intent.amount ?? 0) / 100,
    });
    if (settlement.error) throw settlement.error;
  }
  const row = update.data as JsonMap;
  const { raw_response: _rawResponse, ...safeRow } = row;
  return safeRow;
}

async function createPixTopup(
  admin: any,
  user: { id: string; email?: string | null },
  topup: JsonMap,
  context: Awaited<ReturnType<typeof driverContext>>,
) {
  requireStripeConfig();
  const intent = await stripeRequest<StripePaymentIntent>(
    '/v1/payment_intents',
    {
      method: 'POST',
      body: stripeForm({
        amount: Math.round(Number(topup.amount) * 100),
        currency: 'brl',
        'payment_method_types[0]': 'pix',
        'payment_method_data[type]': 'pix',
        'payment_method_data[billing_details][name]': context.profile.name,
        'payment_method_data[billing_details][email]': user.email ?? undefined,
        'payment_method_data[billing_details][phone]': context.profile.phone || undefined,
        'payment_method_options[pix][expires_after_seconds]': 1800,
        confirm: true,
        description: `Regularização da carteira Rider X`.slice(0, 180),
        'metadata[driver_wallet_topup_id]': topup.id,
        'metadata[driver_id]': context.driver.id,
        'metadata[user_id]': user.id,
        'metadata[payment_purpose]': 'driver_wallet_topup',
        'metadata[payment_method]': 'pix',
      }),
    },
    `driver-wallet-pix-${topup.id}`,
  );
  return updateTopupFromIntent(admin, topup, intent);
}


async function createCardTopup(
  admin: any,
  user: { id: string; email?: string | null },
  topup: JsonMap,
  context: Awaited<ReturnType<typeof driverContext>>,
) {
  requireStripeReady();
  const intent = await stripeRequest<StripePaymentIntent>(
    '/v1/payment_intents',
    {
      method: 'POST',
      body: stripeForm({
        amount: Math.round(Number(topup.amount) * 100),
        currency: 'brl',
        'payment_method_types[0]': 'card',
        description: 'Regularização da carteira Rider X'.slice(0, 180),
        'receipt_email': user.email ?? undefined,
        'metadata[driver_wallet_topup_id]': topup.id,
        'metadata[driver_id]': context.driver.id,
        'metadata[user_id]': user.id,
        'metadata[payment_purpose]': 'driver_wallet_topup',
        'metadata[payment_method]': 'card',
      }),
    },
    `driver-wallet-card-${topup.id}`,
  );
  const update = await admin.from('driver_wallet_topups').update({
    provider: 'stripe',
    provider_environment: stripeConfig().environment,
    stripe_payment_intent_id: intent.id,
    status: intent.status === 'succeeded' ? 'paid' : 'processing',
    status_detail: String(intent.status ?? 'requires_payment_method'),
    raw_response: {
      id: intent.id,
      status: intent.status,
      amount: intent.amount,
      currency: intent.currency,
      payment_method_types: intent.payment_method_types ?? ['card'],
    },
    updated_at: new Date().toISOString(),
  }).eq('id', topup.id).select('*').single();
  if (update.error) throw update.error;
  if (intent.status === 'succeeded') {
    const settlement = await admin.rpc('settle_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_provider_payment_id: intent.id,
      p_paid_amount: Number(intent.amount_received ?? intent.amount ?? 0) / 100,
    });
    if (settlement.error) throw settlement.error;
  }
  return { ...safeTopup(update.data as JsonMap), payment_sheet: paymentSheetPayload(intent) };
}

async function recoverWithStripeBalance(admin: any, topup: JsonMap, driverId: string) {
  requireStripeConfig();
  const existingResult = await admin.from('driver_wallet_stripe_reversals')
    .select('amount').eq('topup_id', topup.id);
  if (existingResult.error) throw existingResult.error;
  let recovered = (existingResult.data ?? []).reduce((sum: number, item: JsonMap) => sum + Number(item.amount ?? 0), 0);
  const target = Number(topup.amount ?? 0);
  if (recovered + 0.01 >= target) {
    const settlement = await admin.rpc('settle_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_provider_payment_id: `stripe-balance:${topup.id}`,
      p_paid_amount: recovered,
    });
    if (settlement.error) throw settlement.error;
    const current = await admin.from('driver_wallet_topups').select('*').eq('id', topup.id).single();
    if (current.error) throw current.error;
    return safeTopup(current.data as JsonMap);
  }

  const availability = await stripeBalanceAvailability(admin, driverId);
  const remaining = Math.round((target - recovered) * 100) / 100;
  if (availability.usable_available + 0.01 < remaining) {
    throw new Error(`Saldo Stripe reversível insuficiente. Disponível agora: R$ ${availability.usable_available.toFixed(2).replace('.', ',')}.`);
  }

  const token = crypto.randomUUID();
  const staleBefore = new Date(Date.now() - 2 * 60 * 1000).toISOString();
  if (topup.provider_creation_token && String(topup.provider_creation_started_at ?? '') < staleBefore) {
    await admin.from('driver_wallet_topups').update({
      provider_creation_token: null, provider_creation_started_at: null,
    }).eq('id', topup.id).eq('provider_creation_token', topup.provider_creation_token);
  }
  const claim = await admin.from('driver_wallet_topups').update({
    provider_creation_token: token,
    provider_creation_started_at: new Date().toISOString(),
    provider: 'stripe',
    provider_environment: stripeConfig().environment,
    status: 'processing',
    status_detail: 'reversing_stripe_transfers',
    updated_at: new Date().toISOString(),
  }).eq('id', topup.id).is('provider_creation_token', null).select('*').maybeSingle();
  if (claim.error) throw claim.error;
  if (!claim.data) {
    const current = await admin.from('driver_wallet_topups').select('*').eq('id', topup.id).single();
    if (current.error) throw current.error;
    return safeTopup(current.data as JsonMap);
  }
  topup = claim.data as JsonMap;

  try {
    for (const transfer of availability.transfers as JsonMap[]) {
      if (recovered + 0.01 >= target) break;
      const transferRemaining = Math.max(0, Number(transfer.amount ?? 0) - Number(transfer.reversed_amount ?? 0));
      const amount = Math.round(Math.min(target - recovered, transferRemaining) * 100) / 100;
      if (amount < 0.01 || !transfer.stripe_transfer_id) continue;
      const reversal = await stripeRequest<StripeTransferReversal>(
        `/v1/transfers/${encodeURIComponent(String(transfer.stripe_transfer_id))}/reversals`,
        {
          method: 'POST',
          body: stripeForm({
            amount: Math.round(amount * 100),
            'metadata[driver_wallet_topup_id]': topup.id,
            'metadata[driver_transfer_id]': transfer.id,
            'metadata[payment_purpose]': 'driver_wallet_stripe_balance',
          }),
        },
        `driver-wallet-balance-${topup.id}-${transfer.id}`,
      );
      const actual = Math.round(Number(reversal.amount ?? Math.round(amount * 100))) / 100;
      const record = await admin.rpc('record_driver_wallet_stripe_reversal_rpc', {
        p_topup_id: topup.id,
        p_driver_transfer_id: transfer.id,
        p_stripe_reversal_id: reversal.id,
        p_amount: actual,
        p_raw_response: reversal,
      });
      if (record.error) throw record.error;
      recovered = Math.round((recovered + actual) * 100) / 100;
    }

    if (recovered + 0.01 < target) {
      throw new Error('A Stripe não conseguiu recuperar todo o valor solicitado a partir dos repasses disponíveis.');
    }
    const settlement = await admin.rpc('settle_driver_wallet_topup_rpc', {
      p_topup_id: topup.id,
      p_provider_payment_id: `stripe-balance:${topup.id}`,
      p_paid_amount: recovered,
    });
    if (settlement.error) throw settlement.error;
    const current = await admin.from('driver_wallet_topups').update({
      provider_creation_token: null,
      provider_creation_started_at: null,
      stripe_balance_reference: `stripe-balance:${topup.id}`,
      stripe_balance_reversed_amount: recovered,
      updated_at: new Date().toISOString(),
    }).eq('id', topup.id).select('*').single();
    if (current.error) throw current.error;
    return safeTopup(current.data as JsonMap);
  } catch (error) {
    await admin.from('driver_wallet_topups').update({
      provider_creation_token: null,
      provider_creation_started_at: null,
      reconciliation_error: error instanceof Error ? error.message.slice(0, 1000) : 'stripe_balance_error',
      updated_at: new Date().toISOString(),
    }).eq('id', topup.id).eq('provider_creation_token', token);
    throw error;
  }
}

async function createBoletoTopup(
  admin: any,
  user: { id: string; email?: string | null },
  topup: JsonMap,
  context: Awaited<ReturnType<typeof driverContext>>,
) {
  requireStripeConfig();
  if (!user.email) throw new Error('Informe um e-mail no perfil para gerar o boleto.');
  const session = await stripeRequest<StripeCheckoutSession>(
    '/v1/checkout/sessions',
    {
      method: 'POST',
      body: stripeForm({
        mode: 'payment',
        success_url: topupReturnUrl('success'),
        cancel_url: topupReturnUrl('cancel'),
        customer_email: user.email,
        'payment_method_types[0]': 'boleto',
        billing_address_collection: 'required',
        'tax_id_collection[enabled]': true,
        expires_at: Math.floor(Date.now() / 1000) + 24 * 60 * 60,
        'line_items[0][price_data][currency]': 'brl',
        'line_items[0][price_data][unit_amount]': Math.round(Number(topup.amount) * 100),
        'line_items[0][price_data][product_data][name]': 'Regularização da carteira Rider X',
        'line_items[0][price_data][product_data][description]': 'Pagamento do saldo devido à plataforma.',
        'line_items[0][quantity]': 1,
        'metadata[driver_wallet_topup_id]': topup.id,
        'metadata[driver_id]': context.driver.id,
        'metadata[user_id]': user.id,
        'metadata[payment_purpose]': 'driver_wallet_topup',
        'payment_intent_data[metadata][driver_wallet_topup_id]': topup.id,
        'payment_intent_data[metadata][driver_id]': context.driver.id,
        'payment_intent_data[metadata][user_id]': user.id,
        'payment_intent_data[metadata][payment_purpose]': 'driver_wallet_topup',
        'payment_intent_data[metadata][payment_method]': 'boleto',
      }),
    },
    `driver-wallet-boleto-${topup.id}`,
  );
  const update = await admin.from('driver_wallet_topups').update({
    stripe_checkout_session_id: session.id,
    checkout_url: session.url ?? null,
    status: 'processing',
    status_detail: 'Aguardando emissão ou pagamento do boleto',
    expires_at: session.expires_at
      ? new Date(session.expires_at * 1000).toISOString()
      : null,
    raw_response: {
      id: session.id,
      payment_status: session.payment_status ?? null,
      status: session.status ?? null,
      expires_at: session.expires_at ?? null,
    },
    updated_at: new Date().toISOString(),
  }).eq('id', topup.id).select('*').single();
  if (update.error) throw update.error;
  const row = update.data as JsonMap;
  const { raw_response: _rawResponse, ...safeRow } = row;
  return safeRow;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    const { supabase, user } = await assertUser(req);
    const admin = createAdminClient();
    const body = await req.json().catch(() => ({})) as JsonMap;
    const action = String(body.action ?? 'summary').trim().toLowerCase();

    if (action === 'summary') {
      const result = await supabase.rpc('get_my_driver_wallet_rpc');
      if (result.error) throw result.error;
      const summary = (result.data ?? {}) as JsonMap;
      const methods = (summary.methods ?? {}) as JsonMap;
      const providers = (summary.providers ?? {}) as JsonMap;
      if (methods.stripe_balance === true && providers.stripe_connect_ready === true) {
        try {
          const context = await driverContext(admin, user);
          const availability = await stripeBalanceAvailability(admin, String(context.driver.id));
          summary.stripe_balance = {
            available: availability.usable_available,
            stripe_available: availability.remote_available,
            reversible_available: availability.reversible_available,
            pending: availability.pending,
            ready: availability.usable_available >= 0.01,
          };
        } catch (balanceError) {
          summary.stripe_balance = {
            available: 0,
            ready: false,
            error: balanceError instanceof Error ? balanceError.message : 'Não foi possível consultar o saldo Stripe.',
          };
        }
      }
      return json({ ok: true, data: summary, backend_version: VERSION }, 200, corsHeaders);
    }

    if (action === 'activate_recovery' || action === 'deactivate_recovery') {
      const enabled = action === 'activate_recovery';
      const result = await supabase.rpc('activate_my_driver_wallet_recovery_rpc', {
        p_enabled: enabled,
      });
      if (result.error) return json({ error: result.error.message }, 400, corsHeaders);
      return json({ ok: true, data: result.data, backend_version: VERSION }, 200, corsHeaders);
    }

    if (action === 'refresh_topup') {
      const topupId = String(body.topup_id ?? '').trim();
      if (!topupId) return json({ error: 'Informe a regularização.' }, 400, corsHeaders);
      const topupResult = await admin.from('driver_wallet_topups').select('*')
        .eq('id', topupId).eq('user_id', user.id).single();
      if (topupResult.error) throw topupResult.error;
      let topup = topupResult.data as JsonMap;
      if (topup.provider === 'asaas' && topup.asaas_payment_id && topup.status !== 'paid') {
        const payment = await retrieveAsaasPayment(String(topup.asaas_payment_id));
        topup = await updateTopupFromAsaas(admin, topup, payment);
      } else if (topup.stripe_payment_intent_id && topup.status !== 'paid') {
        const intent = await stripeRequest<StripePaymentIntent>(
          `/v1/payment_intents/${encodeURIComponent(String(topup.stripe_payment_intent_id))}`,
        );
        topup = await updateTopupFromIntent(admin, topup, intent);
      }
      const { raw_response: _rawResponse, ...safeTopup } = topup;
      return json({ ok: true, data: safeTopup, backend_version: VERSION }, 200, corsHeaders);
    }

    if (action !== 'create_topup') {
      return json({ error: 'Ação inválida.' }, 400, corsHeaders);
    }

    const method = String(body.method ?? '').trim().toLowerCase();
    const amount = amountValue(body.amount);
    const requestKey = String(body.idempotency_key ?? crypto.randomUUID()).trim();
    const context = await driverContext(admin, user);
    if (['pix','boleto'].includes(method) && context.profile.document.length !== 11 && context.profile.document.length !== 14) {
      return json({
        error: 'Cadastre um CPF ou CNPJ válido em Perfil → Dados pessoais antes de gerar Pix ou boleto.',
        code: 'driver_tax_document_required',
        backend_version: VERSION,
      }, 400, corsHeaders);
    }

    const platformResult = await admin.from('platform_operation_settings')
      .select('driver_wallet_pix_provider,asaas_pix_enabled,driver_wallet_card_enabled,driver_wallet_stripe_balance_enabled').eq('id', 1).single();
    if (platformResult.error) throw platformResult.error;
    const pixProvider = method === 'pix'
      ? String(platformResult.data.driver_wallet_pix_provider ?? 'stripe')
      : 'stripe';
    if (method === 'pix' && pixProvider === 'asaas' && platformResult.data.asaas_pix_enabled !== true) {
      return json({ error: 'O Pix Asaas da carteira ainda não está habilitado no Admin.' }, 409, corsHeaders);
    }
    if (method === 'card' && platformResult.data.driver_wallet_card_enabled !== true) {
      return json({ error: 'O pagamento por cartão da carteira está desativado no Admin.' }, 409, corsHeaders);
    }
    if (method === 'stripe_balance' && platformResult.data.driver_wallet_stripe_balance_enabled !== true) {
      return json({ error: 'O uso do saldo Stripe da carteira está desativado no Admin.' }, 409, corsHeaders);
    }

    let topup: JsonMap | null = null;
    if (['card', 'stripe_balance'].includes(method)) {
      const unfinished = await admin.from('driver_wallet_topups').select('*')
        .eq('user_id', user.id).eq('method', method).eq('amount', amount)
        .in('status', ['pending', 'processing'])
        .order('created_at', { ascending: false }).limit(1).maybeSingle();
      if (unfinished.error) throw unfinished.error;
      topup = unfinished.data as JsonMap | null;
    }
    if (!topup) {
      const localResult = await supabase.rpc('create_driver_wallet_topup_rpc', {
        p_method: method,
        p_amount: amount,
        p_idempotency_key: `driver-wallet:${user.id}:${requestKey}`,
      });
      if (localResult.error) return json({ error: localResult.error.message }, 400, corsHeaders);
      topup = localResult.data?.topup as JsonMap;
    }
    if (!topup) throw new Error('Não foi possível criar a regularização.');

    if (topup.status === 'paid' || topup.checkout_url || topup.pix_qr_code || topup.asaas_payment_id || topup.stripe_payment_intent_id || topup.stripe_balance_reference) {
      let responseTopup: JsonMap = safeTopup(topup);
      if (method === 'card' && topup.stripe_payment_intent_id && topup.status !== 'paid') {
        const intent = await stripeRequest<StripePaymentIntent>(
          `/v1/payment_intents/${encodeURIComponent(String(topup.stripe_payment_intent_id))}`,
        );
        responseTopup = { ...responseTopup, payment_sheet: paymentSheetPayload(intent) };
      }
      return json({ ok: true, data: responseTopup, duplicate: true, backend_version: VERSION }, 200, corsHeaders);
    }

    if (method === 'pix') {
      const providerUpdate = await admin.from('driver_wallet_topups').update({
        provider: pixProvider,
        provider_environment: pixProvider === 'asaas' ? asaasConfig().environment : stripeConfig().environment,
        updated_at: new Date().toISOString(),
      }).eq('id', topup.id).select('*').single();
      if (providerUpdate.error) throw providerUpdate.error;
      topup = providerUpdate.data;
      topup = pixProvider === 'asaas'
        ? await createAsaasPixTopup(admin, user, topup, context)
        : await createPixTopup(admin, user, topup, context);
    } else if (method === 'boleto') {
      topup = await createBoletoTopup(admin, user, topup, context);
    } else if (method === 'card') {
      topup = await createCardTopup(admin, user, topup, context);
    } else if (method === 'stripe_balance') {
      topup = await recoverWithStripeBalance(admin, topup, String(context.driver.id));
    } else {
      return json({ error: 'Forma de regularização inválida.' }, 400, corsHeaders);
    }

    return json({
      ok: true, data: topup,
      provider: method === 'pix' ? pixProvider : 'stripe',
      environment: method === 'pix' && pixProvider === 'asaas'
        ? asaasConfig().environment : stripeConfig().environment,
      backend_version: VERSION,
    }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    let message = error instanceof Error ? error.message : '';
    if (!message && error && typeof error === 'object') {
      const value = error as JsonMap;
      message = String(value.message ?? value.error_description ?? value.details ?? value.hint ?? '').trim();
      if (!message && value.error && typeof value.error === 'object') {
        message = String(value.error.message ?? value.error.description ?? '').trim();
      }
    }
    if (!message) message = 'Não foi possível processar a carteira digital.';
    console.error(`[RiderX Driver Wallet ${VERSION}]`, error);
    return json({ error: message, backend_version: VERSION }, 500, corsHeaders);
  }
});
