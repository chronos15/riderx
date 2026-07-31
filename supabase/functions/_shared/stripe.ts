export type StripeCheckoutSession = {
  id: string;
  object?: string;
  url?: string | null;
  status?: string | null;
  payment_status?: string | null;
  payment_intent?: string | { id?: string; status?: string } | null;
  amount_total?: number | null;
  currency?: string | null;
  expires_at?: number | null;
  client_reference_id?: string | null;
  metadata?: Record<string, string> | null;
};

export type StripePaymentIntent = {
  id: string;
  object?: string;
  client_secret?: string | null;
  status?: string | null;
  amount?: number | null;
  amount_received?: number | null;
  currency?: string | null;
  description?: string | null;
  created?: number | null;
  canceled_at?: number | null;
  cancellation_reason?: string | null;
  latest_charge?: string | { id?: string; balance_transaction?: string | null } | null;
  customer?: string | { id?: string } | null;
  transfer_group?: string | null;
  payment_method_types?: string[] | null;
  next_action?: {
    type?: string | null;
    pix_display_qr_code?: {
      data?: string | null;
      image_url_png?: string | null;
      image_url_svg?: string | null;
      hosted_instructions_url?: string | null;
      expires_at?: number | null;
    } | null;
    boleto_display_details?: {
      expires_at?: number | null;
      hosted_voucher_url?: string | null;
      number?: string | null;
      pdf?: string | null;
    } | null;
  } | null;
  last_payment_error?: {
    code?: string | null;
    decline_code?: string | null;
    message?: string | null;
    type?: string | null;
  } | null;
  metadata?: Record<string, string> | null;
};


export type StripeCustomer = {
  id: string;
  email?: string | null;
  name?: string | null;
  metadata?: Record<string, string> | null;
};

export type StripeEphemeralKey = {
  id: string;
  secret?: string | null;
  expires?: number | null;
};

export type StripeAccount = {
  id: string;
  type?: string | null;
  country?: string | null;
  email?: string | null;
  details_submitted?: boolean;
  charges_enabled?: boolean;
  payouts_enabled?: boolean;
  capabilities?: {
    card_payments?: string | null;
    transfers?: string | null;
    [key: string]: unknown;
  } | null;
  requirements?: {
    currently_due?: string[] | null;
    eventually_due?: string[] | null;
    past_due?: string[] | null;
    disabled_reason?: string | null;
    errors?: Array<{ code?: string; reason?: string; requirement?: string }> | null;
  } | null;
  settings?: {
    payouts?: { schedule?: { interval?: string | null } | null } | null;
  } | null;
  metadata?: Record<string, string> | null;
  controller?: {
    stripe_dashboard?: { type?: string | null } | null;
    requirement_collection?: string | null;
  } | null;
};

export type StripeAccountLink = {
  object?: string;
  created?: number;
  expires_at?: number;
  url: string;
};

export type StripeLoginLink = {
  object?: string;
  created?: number;
  url: string;
};

export type StripeTransfer = {
  id: string;
  amount?: number | null;
  amount_reversed?: number | null;
  currency?: string | null;
  destination?: string | { id?: string } | null;
  reversed?: boolean;
  transfer_group?: string | null;
  source_transaction?: string | null;
  metadata?: Record<string, string> | null;
};

export class StripeApiError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly payload: Record<string, unknown>,
  ) {
    super(message);
    this.name = 'StripeApiError';
  }
}

export function stripeApiVersion() {
  return Deno.env.get('STRIPE_API_VERSION')?.trim() || '2024-06-20';
}

export function stripeConfig() {
  const secretKey = Deno.env.get('STRIPE_SECRET_KEY')?.trim() ?? '';
  const publishableKey = Deno.env.get('STRIPE_PUBLISHABLE_KEY')?.trim() ?? '';
  const webhookSecret = Deno.env.get('STRIPE_WEBHOOK_SECRET')?.trim() ?? '';
  const connectWebhookSecret = Deno.env.get('STRIPE_CONNECT_WEBHOOK_SECRET')?.trim() ?? '';
  const environment = Deno.env.get('STRIPE_ENVIRONMENT')?.trim().toLowerCase() ||
    (secretKey.startsWith('sk_live_') ? 'production' : 'test');
  const merchantCountryCode =
    Deno.env.get('STRIPE_MERCHANT_COUNTRY')?.trim().toUpperCase() || 'BR';
  const merchantDisplayName =
    Deno.env.get('STRIPE_MERCHANT_DISPLAY_NAME')?.trim() || 'Rider X';
  const appleMerchantId =
    Deno.env.get('STRIPE_APPLE_MERCHANT_ID')?.trim() || '';

  const configured = secretKey.startsWith('sk_test_') ||
    secretKey.startsWith('sk_live_');
  const clientConfigured = publishableKey.startsWith('pk_test_') ||
    publishableKey.startsWith('pk_live_');
  const webhookConfigured = webhookSecret.startsWith('whsec_');
  const secretIsLive = secretKey.startsWith('sk_live_');
  const publishableIsLive = publishableKey.startsWith('pk_live_');
  const modeMatches = !configured || !clientConfigured ||
    secretIsLive === publishableIsLive;

  return {
    secretKey,
    publishableKey,
    webhookSecret,
    connectWebhookSecret,
    environment,
    merchantCountryCode,
    merchantDisplayName,
    appleMerchantId,
    configured,
    clientConfigured,
    webhookConfigured,
    connectWebhookConfigured: connectWebhookSecret.startsWith('whsec_'),
    modeMatches,
    ready: configured && clientConfigured && webhookConfigured && modeMatches,
  };
}

export function requireStripeConfig() {
  const config = stripeConfig();
  if (!config.configured) {
    throw new Error(
      'A Stripe ainda não está configurada. Cadastre STRIPE_SECRET_KEY nos secrets do Supabase.',
    );
  }
  return config;
}

export function requireStripeReady() {
  const config = requireStripeConfig();
  if (!config.clientConfigured) {
    throw new Error(
      'Cadastre STRIPE_PUBLISHABLE_KEY nos secrets do Supabase para abrir o pagamento nativo.',
    );
  }
  if (!config.modeMatches) {
    throw new Error(
      'STRIPE_SECRET_KEY e STRIPE_PUBLISHABLE_KEY precisam pertencer ao mesmo ambiente (teste ou produção).',
    );
  }
  if (!config.webhookConfigured) {
    throw new Error(
      'Cadastre STRIPE_WEBHOOK_SECRET nos secrets do Supabase antes de liberar pagamentos Stripe.',
    );
  }
  return config;
}

export async function stripeRequest<T>(
  path: string,
  init: RequestInit = {},
  idempotencyKey?: string,
): Promise<T> {
  const { secretKey } = requireStripeConfig();
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 20_000);
  try {
    const response = await fetch(`https://api.stripe.com${path}`, {
      ...init,
      signal: controller.signal,
      headers: {
        Authorization: `Bearer ${secretKey}`,
        'Content-Type': 'application/x-www-form-urlencoded',
        ...(idempotencyKey ? { 'Idempotency-Key': idempotencyKey } : {}),
        ...(init.headers ?? {}),
      },
    });
    const payload = await response.json().catch(() => ({})) as Record<string, unknown>;
    if (!response.ok) {
      const error = payload.error as Record<string, unknown> | undefined;
      const message = String(
        error?.message ?? payload.message ?? 'A Stripe recusou a operação.',
      );
      throw new StripeApiError(message, response.status, payload);
    }
    return payload as T;
  } catch (error) {
    if (error instanceof DOMException && error.name === 'AbortError') {
      throw new Error('A Stripe não respondeu dentro do tempo esperado. Tente novamente.');
    }
    throw error;
  } finally {
    clearTimeout(timeout);
  }
}

export function stripeForm(values: Record<string, unknown>) {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(values)) {
    if (value === undefined || value === null || value === '') continue;
    params.append(key, String(value));
  }
  return params.toString();
}

export function stripePaymentIntentId(
  session: StripeCheckoutSession,
): string | null {
  if (typeof session.payment_intent === 'string') return session.payment_intent;
  if (session.payment_intent && typeof session.payment_intent === 'object') {
    return String(session.payment_intent.id ?? '') || null;
  }
  return null;
}

export function stripeLatestChargeId(intent: StripePaymentIntent) {
  if (typeof intent.latest_charge === 'string') return intent.latest_charge;
  if (intent.latest_charge && typeof intent.latest_charge === 'object') {
    return String(intent.latest_charge.id ?? '') || null;
  }
  return null;
}

export function mapStripeSessionStatus(session: StripeCheckoutSession) {
  if (session.payment_status === 'paid') {
    return { transaction: 'approved', ride: 'paid', detail: 'paid' };
  }
  if (session.status === 'expired') {
    return { transaction: 'expired', ride: 'failed', detail: 'expired' };
  }
  if (session.payment_status === 'unpaid' && session.status === 'complete') {
    return { transaction: 'failed', ride: 'failed', detail: 'unpaid' };
  }
  return { transaction: 'pending', ride: 'pending', detail: 'open' };
}

export function mapStripePaymentIntentStatus(intent: StripePaymentIntent) {
  const status = String(intent.status ?? 'requires_payment_method');
  const paymentError = intent.last_payment_error;
  const detail = String(
    paymentError?.decline_code ??
      paymentError?.code ??
      paymentError?.message ??
      status,
  );
  switch (status) {
    case 'succeeded':
      return { transaction: 'approved', ride: 'paid', detail: 'succeeded' };
    case 'processing':
      return { transaction: 'in_process', ride: 'pending', detail: 'processing' };
    case 'canceled':
      return {
        transaction: 'cancelled',
        ride: 'cancelled',
        detail: intent.cancellation_reason ?? 'canceled',
      };
    case 'requires_payment_method':
      if (paymentError) {
        return { transaction: 'failed', ride: 'failed', detail };
      }
      return {
        transaction: 'pending',
        ride: 'pending',
        detail: 'requires_payment_method',
      };
    case 'requires_action':
    case 'requires_confirmation':
    case 'requires_capture':
      return { transaction: 'pending', ride: 'pending', detail: status };
    default:
      return { transaction: 'pending', ride: 'pending', detail: status };
  }
}

function timingSafeEqualHex(a: string, b: string) {
  if (a.length !== b.length) return false;
  let result = 0;
  for (let index = 0; index < a.length; index++) {
    result |= a.charCodeAt(index) ^ b.charCodeAt(index);
  }
  return result === 0;
}

export async function verifyStripeSignature(
  rawBody: string,
  signatureHeader: string,
  secret: string,
  toleranceSeconds = 300,
) {
  const parts = signatureHeader.split(',').map((part) => part.trim());
  const timestamp = parts.find((part) => part.startsWith('t='))?.slice(2) ?? '';
  const signatures = parts
    .filter((part) => part.startsWith('v1='))
    .map((part) => part.slice(3));
  if (!timestamp || signatures.length === 0 || !secret) return false;
  const seconds = Number(timestamp);
  if (!Number.isFinite(seconds)) return false;
  if (Math.abs(Math.floor(Date.now() / 1000) - seconds) > toleranceSeconds) {
    return false;
  }

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signed = await crypto.subtle.sign(
    'HMAC',
    key,
    new TextEncoder().encode(`${timestamp}.${rawBody}`),
  );
  const expected = Array.from(new Uint8Array(signed))
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
  return signatures.some((signature) => timingSafeEqualHex(signature, expected));
}
