type JsonMap = Record<string, any>;

export class AsaasApiError extends Error {
  constructor(message: string, public readonly status: number, public readonly payload: unknown) {
    super(message);
    this.name = 'AsaasApiError';
  }
}

export function isDefinitiveAsaasFailure(error: unknown) {
  return error instanceof AsaasApiError && error.status >= 400 && error.status < 500 && ![408, 409, 425, 429].includes(error.status);
}

export type AsaasPayment = JsonMap & {
  id: string;
  customer?: string;
  billingType?: string;
  status?: string;
  value?: number;
  netValue?: number;
  externalReference?: string | null;
  dueDate?: string;
  paymentDate?: string | null;
  clientPaymentDate?: string | null;
  confirmedDate?: string | null;
  dateCreated?: string | null;
  invoiceUrl?: string | null;
  transactionReceiptUrl?: string | null;
  refunds?: JsonMap[];
};

export type AsaasTransfer = JsonMap & {
  id: string;
  status?: string;
  value?: number;
  netValue?: number;
  effectiveDate?: string | null;
  endToEndIdentifier?: string | null;
  failReason?: string | null;
  transactionReceiptUrl?: string | null;
  externalReference?: string | null;
  dateCreated?: string | null;
};

export function asaasConfig() {
  const requestedEnvironment = (Deno.env.get('ASAAS_ENVIRONMENT') || 'sandbox').trim().toLowerCase();
  const environment = requestedEnvironment === 'production' ? 'production' : 'sandbox';
  const apiKey = (Deno.env.get('ASAAS_API_KEY') || '').trim();
  const webhookToken = (Deno.env.get('ASAAS_WEBHOOK_TOKEN') || '').trim();
  const baseUrl = environment === 'production'
    ? 'https://api.asaas.com/v3'
    : 'https://api-sandbox.asaas.com/v3';
  return {
    environment,
    apiKey,
    webhookToken,
    baseUrl,
    ready: apiKey.length >= 20,
    webhookReady: webhookToken.length >= 16,
    environmentWasNormalized: requestedEnvironment !== environment,
  };
}

function errorMessage(payload: unknown, status: number) {
  if (payload && typeof payload === 'object') {
    const map = payload as JsonMap;
    const errors = Array.isArray(map.errors) ? map.errors : [];
    const details = errors
      .map((item: JsonMap) => String(item?.description || item?.message || '').trim())
      .filter(Boolean)
      .join(' ');
    if (details) return details;
    if (map.message) return String(map.message);
  }
  return `O Asaas recusou a operação (${status}).`;
}

export async function asaasRequest<T = JsonMap>(
  path: string,
  init: RequestInit = {},
): Promise<T> {
  const config = asaasConfig();
  if (!config.ready) throw new Error('ASAAS_API_KEY não configurada no Supabase.');

  const method = String(init.method ?? 'GET').toUpperCase();
  // POST de cobrança/estorno/transferência não é repetido automaticamente:
  // a camada chamadora recupera pelo externalReference antes de criar novamente.
  const maxAttempts = ['GET', 'PUT', 'DELETE'].includes(method) ? 3 : 1;
  let lastError: unknown = null;

  for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 20_000);
    try {
      const response = await fetch(`${config.baseUrl}${path}`, {
        ...init,
        signal: controller.signal,
        headers: {
          'content-type': 'application/json',
          'accept': 'application/json',
          'access_token': config.apiKey,
          'user-agent': `RiderX/10.46.7 (Supabase Edge; ${config.environment})`,
          ...(init.headers || {}),
        },
      });

      const text = await response.text();
      let payload: unknown = {};
      if (text) {
        try { payload = JSON.parse(text); } catch (_) { payload = { message: text }; }
      }
      if (response.ok) return payload as T;

      const apiError = new AsaasApiError(errorMessage(payload, response.status), response.status, payload);
      const retryable = [408, 425, 429, 500, 502, 503, 504].includes(response.status);
      if (!retryable || attempt >= maxAttempts) throw apiError;
      lastError = apiError;
    } catch (error) {
      const timeoutError = error instanceof DOMException && error.name === 'AbortError';
      const normalized = timeoutError
        ? new Error('O Asaas demorou mais de 20 segundos para responder. Tente novamente.')
        : error;
      const retryableNetwork = !(normalized instanceof AsaasApiError);
      if (!retryableNetwork || attempt >= maxAttempts) {
        if (normalized instanceof AsaasApiError) throw normalized;
        const detail = normalized instanceof Error ? normalized.message : String(normalized);
        throw new Error(`Não foi possível conectar à API do Asaas: ${detail}`);
      }
      lastError = normalized;
    } finally {
      clearTimeout(timeout);
    }

    await new Promise((resolve) => setTimeout(resolve, 400 * attempt));
  }

  if (lastError instanceof Error) throw lastError;
  throw new Error('Não foi possível concluir a comunicação com o Asaas.');
}

export function cleanDocument(value: unknown) {
  return String(value ?? '').replace(/\D/g, '');
}

export function asaasPaymentState(status: unknown) {
  const normalized = String(status ?? '').toUpperCase();
  if (['RECEIVED', 'RECEIVED_IN_CASH'].includes(normalized)) {
    return { transaction: 'approved', ride: 'paid', settled: true };
  }
  if (['REFUNDED'].includes(normalized)) {
    return { transaction: 'refunded', ride: 'refunded', settled: true };
  }
  if (['PARTIALLY_REFUNDED'].includes(normalized)) {
    return { transaction: 'partially_refunded', ride: 'partially_refunded', settled: true };
  }
  if (['OVERDUE'].includes(normalized)) {
    return { transaction: 'expired', ride: 'pending', settled: false };
  }
  if (['DELETED', 'CANCELLED'].includes(normalized)) {
    return { transaction: 'cancelled', ride: 'cancelled', settled: false };
  }
  if (['CHARGEBACK_REQUESTED', 'CHARGEBACK_DISPUTE', 'AWAITING_CHARGEBACK_REVERSAL'].includes(normalized)) {
    return { transaction: 'charged_back', ride: 'charged_back', settled: true };
  }
  if (['REFUND_REQUESTED', 'REFUND_IN_PROGRESS'].includes(normalized)) {
    return { transaction: 'refund_pending', ride: 'refund_pending', settled: false };
  }
  if (['PENDING', 'CONFIRMED', 'AWAITING_RISK_ANALYSIS'].includes(normalized)) {
    return { transaction: 'in_process', ride: 'pending', settled: false };
  }
  return { transaction: 'pending', ride: 'pending', settled: false };
}

export function asaasTransferState(status: unknown) {
  const normalized = String(status ?? '').toUpperCase();
  if (normalized === 'DONE') return 'transferred';
  if (['FAILED', 'BLOCKED', 'CANCELLED'].includes(normalized)) return 'failed';
  if (['PENDING', 'BANK_PROCESSING', 'IN_BANK_PROCESSING'].includes(normalized)) return 'processing';
  return 'processing';
}

export async function ensureAsaasCustomer(
  admin: any,
  user: { id: string; email?: string | null },
  profile: JsonMap,
) {
  const document = cleanDocument(profile.tax_document);
  if (document.length !== 11 && document.length !== 14) {
    throw new Error('Cadastre um CPF ou CNPJ válido antes de gerar a cobrança.');
  }

  const desired: JsonMap = {
    name: String(profile.name || '').trim() || 'Cliente Rider X',
    cpfCnpj: document,
    externalReference: user.id,
    notificationDisabled: true,
  };
  const email = String(user.email || '').trim();
  const phone = String(profile.phone || '').replace(/\D/g, '').trim();
  if (email) desired.email = email;
  if (phone) desired.mobilePhone = phone;

  const synchronizeCustomer = async (customer: JsonMap) => {
    const currentDocument = cleanDocument(customer.cpfCnpj);
    const needsUpdate = currentDocument !== document
      || String(customer.externalReference ?? '').trim() !== user.id
      || (!String(customer.name ?? '').trim() && desired.name)
      || (!String(customer.email ?? '').trim() && email)
      || (!cleanDocument(customer.mobilePhone ?? customer.phone) && phone);
    if (!needsUpdate) return customer;
    return asaasRequest<JsonMap>(`/customers/${encodeURIComponent(String(customer.id))}`, {
      method: 'PUT',
      body: JSON.stringify(desired),
    });
  };

  const existing = await admin.from('payment_provider_customer_links')
    .select('*').eq('user_id', user.id).eq('provider', 'asaas').maybeSingle();
  if (existing.error) throw existing.error;
  if (existing.data?.provider_customer_id) {
    try {
      const customer = await asaasRequest<JsonMap>(
        `/customers/${encodeURIComponent(existing.data.provider_customer_id)}`,
      );
      return await synchronizeCustomer(customer);
    } catch (error) {
      if (!(error instanceof AsaasApiError) || error.status !== 404) throw error;
      // O vínculo será recriado somente quando o cadastro realmente não existir.
    }
  }

  const canUseCustomer = async (candidate: JsonMap) => {
    const candidateId = String(candidate?.id ?? '').trim();
    if (!candidateId) return false;
    const linked = await admin.from('payment_provider_customer_links')
      .select('user_id')
      .eq('provider', 'asaas')
      .eq('provider_customer_id', candidateId)
      .maybeSingle();
    if (linked.error) throw linked.error;
    return !linked.data || String(linked.data.user_id) === user.id;
  };

  const query = new URLSearchParams({ externalReference: user.id, limit: '10' });
  const located = await asaasRequest<{ data?: JsonMap[] }>(`/customers?${query.toString()}`);
  let customer: JsonMap | null = null;
  for (const candidate of Array.isArray(located.data) ? located.data : []) {
    if (await canUseCustomer(candidate)) {
      customer = candidate;
      break;
    }
  }

  if (!customer) {
    const byDocument = await asaasRequest<{ data?: JsonMap[] }>(
      `/customers?${new URLSearchParams({ cpfCnpj: document, limit: '10' }).toString()}`,
    );
    for (const candidate of Array.isArray(byDocument.data) ? byDocument.data : []) {
      if (await canUseCustomer(candidate)) {
        customer = candidate;
        break;
      }
    }
  }

  if (customer) {
    customer = await synchronizeCustomer(customer);
  } else {
    // O Asaas aceita clientes duplicados. Criamos um registro separado quando
    // o mesmo CPF/CNPJ pertence a contas RiderX distintas (ex.: Cliente e
    // Motorista), preservando externalReference e vínculo de cada usuário.
    customer = await asaasRequest<JsonMap>('/customers', {
      method: 'POST',
      body: JSON.stringify(desired),
    });
  }

  const saved = await admin.from('payment_provider_customer_links').upsert({
    user_id: user.id,
    provider: 'asaas',
    provider_customer_id: customer.id,
    provider_environment: asaasConfig().environment,
    updated_at: new Date().toISOString(),
  }, { onConflict: 'user_id,provider' });
  if (saved.error) throw saved.error;
  return customer;
}

export async function createAsaasPixCharge(params: {
  customerId: string;
  value: number;
  externalReference: string;
  description: string;
  dueDate: string;
}) {
  const payment = await asaasRequest<AsaasPayment>('/payments', {
    method: 'POST',
    body: JSON.stringify({
      customer: params.customerId,
      billingType: 'PIX',
      value: Math.round(params.value * 100) / 100,
      dueDate: params.dueDate,
      description: params.description,
      externalReference: params.externalReference,
    }),
  });
  let qr: JsonMap | null = null;
  let lastQrError: unknown = null;
  for (let attempt = 0; attempt < 4; attempt += 1) {
    try {
      const current = await asaasRequest<JsonMap>(`/payments/${encodeURIComponent(payment.id)}/pixQrCode`);
      if (String(current.payload ?? '').trim() || String(current.encodedImage ?? '').trim()) {
        qr = current;
        break;
      }
      lastQrError = new Error('QR Code Pix ainda indisponível no Asaas.');
    } catch (error) {
      lastQrError = error;
    }
    if (attempt < 3) await new Promise((resolve) => setTimeout(resolve, 300 * (attempt + 1)));
  }
  if (!qr) throw lastQrError ?? new Error('O Asaas criou a cobrança, mas não disponibilizou o QR Code Pix.');
  return { payment, qr };
}

export function retrieveAsaasPayment(id: string) {
  return asaasRequest<AsaasPayment>(`/payments/${encodeURIComponent(id)}`);
}

export async function cancelAsaasPayment(id: string) {
  const current = await retrieveAsaasPayment(id);
  const state = asaasPaymentState(current.status);
  if (state.settled) throw new Error('A cobrança Pix já foi paga e deve ser estornada, não cancelada.');
  if (['DELETED', 'CANCELLED'].includes(String(current.status ?? '').toUpperCase())) return current;
  return asaasRequest<JsonMap>(`/payments/${encodeURIComponent(id)}`, { method: 'DELETE' });
}

export function refundAsaasPayment(id: string, value: number, description: string) {
  return asaasRequest<JsonMap>(`/payments/${encodeURIComponent(id)}/refund`, {
    method: 'POST',
    body: JSON.stringify({ value: Math.round(value * 100) / 100, description }),
  });
}

export function createAsaasPixTransfer(params: {
  value: number;
  pixKey: string;
  pixKeyType: string;
  description: string;
  externalReference: string;
}) {
  return asaasRequest<AsaasTransfer>('/transfers', {
    method: 'POST',
    body: JSON.stringify({
      value: Math.round(params.value * 100) / 100,
      pixAddressKey: params.pixKey,
      pixAddressKeyType: params.pixKeyType,
      operationType: 'PIX',
      description: params.description,
      externalReference: params.externalReference,
    }),
  });
}

export function retrieveAsaasTransfer(id: string) {
  return asaasRequest<AsaasTransfer>(`/transfers/${encodeURIComponent(id)}`);
}

export function safeAsaasPayment(payment: AsaasPayment) {
  return {
    id: payment.id,
    status: payment.status ?? null,
    billingType: payment.billingType ?? null,
    value: payment.value ?? null,
    netValue: payment.netValue ?? null,
    externalReference: payment.externalReference ?? null,
    dueDate: payment.dueDate ?? null,
    paymentDate: payment.paymentDate ?? null,
    clientPaymentDate: payment.clientPaymentDate ?? null,
    invoiceUrl: payment.invoiceUrl ?? null,
    transactionReceiptUrl: payment.transactionReceiptUrl ?? null,
    dateCreated: payment.dateCreated ?? null,
    refunds: Array.isArray(payment.refunds)
      ? payment.refunds.map((item) => ({ id: item?.id ?? null, value: item?.value ?? null, status: item?.status ?? null }))
      : [],
  };
}

export function safeAsaasTransfer(transfer: AsaasTransfer) {
  return {
    id: transfer.id,
    status: transfer.status ?? null,
    value: transfer.value ?? null,
    netValue: transfer.netValue ?? null,
    effectiveDate: transfer.effectiveDate ?? null,
    endToEndIdentifier: transfer.endToEndIdentifier ?? null,
    failReason: transfer.failReason ?? null,
    transactionReceiptUrl: transfer.transactionReceiptUrl ?? null,
    externalReference: transfer.externalReference ?? null,
    dateCreated: transfer.dateCreated ?? null,
  };
}

export async function findAsaasPaymentByExternalReference(externalReference: string) {
  const query = new URLSearchParams({ externalReference, limit: '10', offset: '0' });
  const result = await asaasRequest<{ data?: AsaasPayment[] }>(`/payments?${query.toString()}`);
  const payments = Array.isArray(result.data) ? result.data : [];
  return payments.sort((a, b) => {
    const byDate = String(b.dateCreated ?? '').localeCompare(String(a.dateCreated ?? ''));
    return byDate || String(b.id).localeCompare(String(a.id));
  })[0] ?? null;
}

export function getAsaasPixQrCode(paymentId: string) {
  return asaasRequest<JsonMap>(`/payments/${encodeURIComponent(paymentId)}/pixQrCode`);
}

export async function findAsaasTransferByExternalReference(externalReference: string) {
  const query = new URLSearchParams({ externalReference, limit: '10', offset: '0' });
  const result = await asaasRequest<{ data?: AsaasTransfer[] }>(`/transfers?${query.toString()}`);
  const transfers = Array.isArray(result.data) ? result.data : [];
  return transfers.sort((a, b) => {
    const byDate = String(b.dateCreated ?? '').localeCompare(String(a.dateCreated ?? ''));
    return byDate || String(b.id).localeCompare(String(a.id));
  })[0] ?? null;
}
