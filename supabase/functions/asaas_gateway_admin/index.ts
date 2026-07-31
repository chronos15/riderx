import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { asaasConfig, asaasRequest } from '../_shared/asaas.ts';
import { FINANCIAL_BACKEND_VERSION } from '../_shared/asaas_reconciliation.ts';
import { processAsaasWebhookRow } from '../_shared/asaas_webhook_queue.ts';

type JsonMap = Record<string, any>;
const VERSION = FINANCIAL_BACKEND_VERSION;

function readableError(error: unknown): string {
  if (error instanceof Error && error.message.trim()) return error.message.trim();
  if (error && typeof error === 'object') {
    const value = error as Record<string, unknown>;
    for (const key of ['message', 'description', 'error_description', 'details', 'hint', 'error', 'code']) {
      const candidate = value[key];
      if (typeof candidate === 'string' && candidate.trim()) return candidate.trim();
      if (candidate && typeof candidate === 'object') {
        const nested = candidate as Record<string, unknown>;
        for (const nestedKey of ['message', 'description', 'details', 'hint', 'code']) {
          const text = nested[nestedKey];
          if (typeof text === 'string' && text.trim()) return text.trim();
        }
      }
    }
    try {
      const encoded = JSON.stringify(error);
      if (encoded && encoded !== '{}') return encoded;
    } catch (_) { /* fallback */ }
  }
  const text = String(error ?? '').trim();
  return text && !/^\[object\s+object\]$/i.test(text)
    ? text
    : 'Não foi possível validar a configuração do Asaas.';
}

function webhookUrl() {
  const supabaseUrl = String(Deno.env.get('SUPABASE_URL') ?? '').replace(/\/$/, '');
  if (!supabaseUrl) throw new Error('SUPABASE_URL não disponível na Edge Function.');
  return `${supabaseUrl}/functions/v1/asaas_webhook`;
}

async function testWebhookEndpoint(config: ReturnType<typeof asaasConfig>) {
  if (!config.webhookReady) {
    return { ready: false, status: 0, message: 'ASAAS_WEBHOOK_TOKEN não configurado.' };
  }
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 10_000);
  try {
    const response = await fetch(webhookUrl(), {
      method: 'POST',
      signal: controller.signal,
      headers: { 'content-type': 'application/json', 'asaas-access-token': config.webhookToken },
      body: JSON.stringify({
        id: `riderx-health-${crypto.randomUUID()}`,
        event: 'RIDERX_HEALTH_CHECK',
        health: { source: 'asaas_gateway_admin', version: VERSION },
      }),
    });
    const text = await response.text();
    let data: JsonMap = {};
    if (text) {
      try { data = JSON.parse(text) as JsonMap; } catch (_) { data = { message: text }; }
    }
    return {
      ready: response.ok && data.health === true && data.backend_version === VERSION,
      status: response.status,
      message: response.ok
        ? data.backend_version === VERSION
          ? 'Endpoint do webhook respondeu corretamente.'
          : `Webhook publicado em versão diferente (${data.backend_version ?? 'desconhecida'}).`
        : `Webhook respondeu HTTP ${response.status}: ${text.slice(0, 240)}`,
    };
  } catch (error) {
    return { ready: false, status: 0, message: `Não foi possível acessar o webhook: ${readableError(error)}` };
  } finally {
    clearTimeout(timeout);
  }
}

async function retryPendingWebhookEvents(admin: any, limit = 20) {
  const pending = await admin.from('payment_webhook_events').select('*')
    .eq('provider', 'asaas')
    .in('processing_status', ['queued', 'retry', 'unmatched', 'processing', 'dead_letter'])
    .order('created_at', { ascending: true })
    .limit(limit);
  if (pending.error) throw pending.error;
  const results: JsonMap[] = [];
  for (const row of pending.data ?? []) {
    if (row.processing_status === 'dead_letter') {
      const reset = await admin.from('payment_webhook_events').update({
        processing_status: 'retry',
        processing_attempts: 0,
        processing_started_at: null,
        next_retry_at: new Date().toISOString(),
        processing_error: null,
        updated_at: new Date().toISOString(),
      }).eq('id', row.id).select('*').single();
      if (reset.error) throw reset.error;
      results.push(await processAsaasWebhookRow(admin, reset.data));
    } else {
      results.push(await processAsaasWebhookRow(admin, row));
    }
  }
  return results;
}

async function integrity(admin: any) {
  const result = await admin.rpc('admin_financial_integrity_report_rpc', { p_limit: 25 });
  if (result.error) throw result.error;
  return result.data as JsonMap;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.', backend_version: VERSION }, 405, corsHeaders);
  try {
    const { user, supabase } = await assertUser(req);
    const admin = createAdminClient();
    const profile = await admin.from('profiles').select('role,status').eq('id', user.id).maybeSingle();
    if (profile.error) throw profile.error;
    if (profile.data?.role !== 'admin' || profile.data?.status !== 'active') {
      return json({ error: 'Apenas administradores ativos podem validar o gateway.', backend_version: VERSION }, 403, corsHeaders);
    }

    const body = await req.json().catch(() => ({})) as JsonMap;
    const action = String(body.action ?? 'health').toLowerCase();
    if (!['health', 'retry_webhooks'].includes(action)) {
      return json({ error: 'Ação inválida.', backend_version: VERSION }, 400, corsHeaders);
    }

    const config = asaasConfig();
    if (!config.ready) {
      return json({ data: {
        ready: false,
        webhook_ready: config.webhookReady,
        environment: config.environment,
        message: 'ASAAS_API_KEY não configurada nos Secrets do Supabase.',
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    await asaasRequest('/customers?limit=1&offset=0');
    const webhook = await testWebhookEndpoint(config);
    const retryResults = action === 'retry_webhooks' ? await retryPendingWebhookEvents(admin, 30) : [];
    const report = await integrity(supabase);
    const summary = report?.summary ?? {};
    const queuePending = Number(summary.webhook_queued ?? 0);
    const queueDead = Number(summary.webhook_dead_letter ?? 0);

    return json({ data: {
      ready: true,
      webhook_ready: webhook.ready,
      webhook_http_status: webhook.status,
      webhook_message: webhook.message,
      failed_webhook_events: queuePending + queueDead,
      requeued_webhook_events: retryResults.filter((item) => item.ok).length,
      retry_failed_events: retryResults.filter((item) => !item.ok).length,
      financial_integrity: report,
      environment: config.environment,
      message: webhook.ready
        ? queuePending + queueDead > 0
          ? `Gateway operacional. Existem ${queuePending + queueDead} item(ns) na fila interna de conciliação.`
          : 'Credencial Asaas, webhook e fila financeira estão operacionais.'
        : `Credencial Asaas válida, mas o webhook precisa de atenção: ${webhook.message}`,
      backend_version: VERSION,
    } }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    const message = readableError(error);
    console.error(`[RiderX Asaas Admin ${VERSION}]`, error);
    return json({ error: `${message} [backend ${VERSION}]`, backend_version: VERSION }, 500, corsHeaders);
  }
});
