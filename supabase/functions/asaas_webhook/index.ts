import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createAdminClient, json } from '../_shared/client.ts';
import { asaasConfig } from '../_shared/asaas.ts';
import { FINANCIAL_BACKEND_VERSION } from '../_shared/asaas_reconciliation.ts';
import { processAsaasWebhookRow } from '../_shared/asaas_webhook_queue.ts';

type JsonMap = Record<string, any>;
const VERSION = FINANCIAL_BACKEND_VERSION;

function secureEquals(a: string, b: string) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function scheduleBackground(task: Promise<unknown>) {
  const runtime = (globalThis as JsonMap).EdgeRuntime;
  if (runtime && typeof runtime.waitUntil === 'function') {
    runtime.waitUntil(task);
    return;
  }
  task.catch((error) => console.error(`[RiderX Asaas Webhook ${VERSION}]`, error));
}

async function processWithImmediateRetry(admin: any, row: JsonMap) {
  let lastResult: JsonMap | null = null;
  for (let attempt = 1; attempt <= 3; attempt += 1) {
    lastResult = await processAsaasWebhookRow(admin, row);
    if (lastResult.ok || lastResult.status === 'unmatched' || lastResult.status === 'dead_letter') return lastResult;
    if (attempt < 3) await new Promise((resolve) => setTimeout(resolve, attempt * 750));
    const refreshed = await admin.from('payment_webhook_events').select('*').eq('id', row.id).single();
    if (refreshed.error) throw refreshed.error;
    row = refreshed.data as JsonMap;
  }
  return lastResult;
}

function eventObjectId(event: JsonMap) {
  const payment = event.payment as JsonMap | undefined;
  const transfer = event.transfer as JsonMap | undefined;
  const refund = event.refund as JsonMap | undefined;
  const customer = event.customer as JsonMap | undefined;
  return String(payment?.id ?? transfer?.id ?? refund?.id ?? customer?.id ?? '').trim() || null;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { status: 200 });

  if (req.method === 'GET') {
    const config = asaasConfig();
    let queue: JsonMap = {};
    try {
      const admin = createAdminClient();
      const [pending, deadLetter] = await Promise.all([
        admin.from('payment_webhook_events').select('id', { count: 'exact', head: true })
          .eq('provider', 'asaas').in('processing_status', ['queued', 'processing', 'retry', 'unmatched']),
        admin.from('payment_webhook_events').select('id', { count: 'exact', head: true })
          .eq('provider', 'asaas').eq('processing_status', 'dead_letter'),
      ]);
      queue = { pending: pending.count ?? 0, dead_letter: deadLetter.count ?? 0 };
    } catch (_) {
      queue = { pending: null, dead_letter: null };
    }
    return json({
      service: 'asaas_webhook',
      status: 'online',
      webhook_token_configured: config.webhookReady,
      environment: config.environment,
      queue,
      backend_version: VERSION,
    }, 200);
  }

  if (req.method !== 'POST') return json({ error: 'Método não permitido.', backend_version: VERSION }, 405);

  try {
    const config = asaasConfig();
    const receivedToken = (req.headers.get('asaas-access-token') || '').trim();
    if (!config.webhookReady) {
      console.error(`[RiderX Asaas Webhook ${VERSION}] ASAAS_WEBHOOK_TOKEN ausente.`);
      return json({ error: 'ASAAS_WEBHOOK_TOKEN não configurado no Supabase.', backend_version: VERSION }, 503);
    }
    if (!secureEquals(receivedToken, config.webhookToken)) {
      console.error(`[RiderX Asaas Webhook ${VERSION}] token inválido.`);
      return json({ error: 'Token de webhook Asaas inválido.', backend_version: VERSION }, 401);
    }

    let event: JsonMap;
    try {
      event = await req.json();
    } catch (_) {
      return json({ error: 'Payload inválido.', backend_version: VERSION }, 400);
    }

    const eventType = String(event.event ?? '').trim().toUpperCase();
    if (eventType === 'RIDERX_HEALTH_CHECK') {
      return json({
        received: true,
        health: true,
        environment: config.environment,
        backend_version: VERSION,
      }, 200);
    }

    const objectId = eventObjectId(event);
    const rawEventId = String(event.id ?? '').trim();
    const eventId = rawEventId || `${eventType || 'EVENT'}:${objectId || crypto.randomUUID()}`;
    const admin = createAdminClient();

    const existing = await admin.from('payment_webhook_events').select('*')
      .eq('provider', 'asaas').eq('provider_event_id', eventId).maybeSingle();
    if (existing.error) throw existing.error;
    if (existing.data?.processed_at || ['processed', 'ignored'].includes(String(existing.data?.processing_status ?? ''))) {
      return json({ received: true, duplicate: true, backend_version: VERSION }, 200);
    }

    let row = existing.data as JsonMap | null;
    if (!row) {
      const inserted = await admin.from('payment_webhook_events').insert({
        provider: 'asaas',
        provider_event_id: eventId,
        provider_payment_id: objectId,
        event_type: eventType || 'UNKNOWN',
        signature_valid: true,
        payload: event,
        processing_status: 'queued',
        next_retry_at: new Date().toISOString(),
      }).select('*').single();
      if (inserted.error) {
        if (String(inserted.error.code ?? '') !== '23505') throw inserted.error;
        const raced = await admin.from('payment_webhook_events').select('*')
          .eq('provider', 'asaas').eq('provider_event_id', eventId).single();
        if (raced.error) throw raced.error;
        row = raced.data as JsonMap;
      } else {
        row = inserted.data as JsonMap;
      }
    } else {
      const refreshed = await admin.from('payment_webhook_events').update({
        payload: event,
        provider_payment_id: objectId,
        event_type: eventType || row.event_type || 'UNKNOWN',
        signature_valid: true,
        processing_status: row.processing_status === 'dead_letter' ? 'retry' : row.processing_status,
        next_retry_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      }).eq('id', row.id).select('*').single();
      if (refreshed.error) throw refreshed.error;
      row = refreshed.data as JsonMap;
    }

    // A resposta 200 é emitida após persistir o evento. Falhas internas de
    // conciliação ficam na fila Rider X e não interrompem a fila do Asaas.
    scheduleBackground(processWithImmediateRetry(admin, row));
    return json({
      received: true,
      queued: true,
      event_type: eventType || null,
      event_id: eventId,
      backend_version: VERSION,
    }, 200);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    console.error(`[RiderX Asaas Webhook ${VERSION}] falha de recepção`, error);
    return json({ error: message, backend_version: VERSION }, 500);
  }
});
