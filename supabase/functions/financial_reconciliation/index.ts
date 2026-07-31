import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { asaasConfig, retrieveAsaasPayment, retrieveAsaasTransfer } from '../_shared/asaas.ts';
import {
  applyAsaasPayment,
  applyAsaasTransfer,
  FINANCIAL_BACKEND_VERSION,
  recoverAsaasPaymentByReference,
  recoverAsaasTransferByReference,
} from '../_shared/asaas_reconciliation.ts';
import { processAsaasWebhookRow } from '../_shared/asaas_webhook_queue.ts';

type JsonMap = Record<string, any>;
const VERSION = FINANCIAL_BACKEND_VERSION;

function readableError(error: unknown) {
  if (error instanceof Error && error.message.trim()) return error.message.trim();
  if (error && typeof error === 'object') {
    const value = error as JsonMap;
    for (const key of ['message', 'description', 'details', 'hint', 'error']) {
      if (typeof value[key] === 'string' && value[key].trim()) return value[key].trim();
    }
    try {
      const text = JSON.stringify(error);
      if (text && text !== '{}') return text;
    } catch (_) { /* fallback */ }
  }
  return String(error ?? 'Falha desconhecida na conciliação financeira.');
}

async function assertAdmin(req: Request) {
  const { user, supabase } = await assertUser(req);
  const admin = createAdminClient();
  const profile = await admin.from('profiles').select('role,status').eq('id', user.id).maybeSingle();
  if (profile.error) throw profile.error;
  if (profile.data?.role !== 'admin' || profile.data?.status !== 'active') {
    throw new Response(JSON.stringify({ error: 'Apenas administradores ativos podem conciliar pagamentos.' }), {
      status: 403,
      headers: { ...corsHeaders, 'content-type': 'application/json' },
    });
  }
  return { admin, userClient: supabase };
}

async function integrityReport(admin: any, limit: number) {
  const result = await admin.rpc('admin_financial_integrity_report_rpc', { p_limit: limit });
  if (result.error) throw result.error;
  return result.data as JsonMap;
}

async function markEntityError(admin: any, table: string, id: string, error: unknown) {
  const current = await admin.from(table).select('reconciliation_attempts').eq('id', id).maybeSingle();
  const attempts = Number(current.data?.reconciliation_attempts ?? 0) + 1;
  await admin.from(table).update({
    reconciliation_attempts: attempts,
    reconciliation_error: readableError(error).slice(0, 1000),
    last_provider_sync_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
  }).eq('id', id);
}

async function reconcileWebhooks(admin: any, limit: number) {
  const now = Date.now();
  const query = await admin.from('payment_webhook_events').select('*')
    .eq('provider', 'asaas')
    .in('processing_status', ['queued', 'retry', 'unmatched', 'processing', 'dead_letter'])
    .order('created_at', { ascending: true })
    .limit(limit * 2);
  if (query.error) throw query.error;
  const due = (query.data ?? []).filter((row: JsonMap) => {
    if (String(row.processing_status ?? '') === 'processing') {
      const started = new Date(String(row.processing_started_at ?? '')).getTime();
      if (Number.isFinite(started) && started > now - 90_000) return false;
    }
    if (!row.next_retry_at) return true;
    const date = new Date(String(row.next_retry_at));
    return !Number.isFinite(date.getTime()) || date.getTime() <= now;
  }).slice(0, limit);
  const results: JsonMap[] = [];
  for (const row of due) {
    let candidate = row;
    if (String(row.processing_status ?? '') === 'dead_letter') {
      const reset = await admin.from('payment_webhook_events').update({
        processing_status: 'retry',
        processing_attempts: 0,
        processing_started_at: null,
        next_retry_at: new Date().toISOString(),
        processing_error: null,
        updated_at: new Date().toISOString(),
      }).eq('id', row.id).select('*').single();
      if (reset.error) throw reset.error;
      candidate = reset.data as JsonMap;
    }
    results.push(await processAsaasWebhookRow(admin, candidate));
  }
  return results;
}

async function reconcileTransactions(admin: any, limit: number) {
  const query = await admin.from('payment_transactions').select('*')
    .eq('provider', 'asaas')
    .in('status', ['pending', 'in_process', 'approved', 'refund_pending', 'partially_refunded', 'refunded', 'expired', 'cancelled'])
    .order('updated_at', { ascending: true })
    .limit(limit);
  if (query.error) throw query.error;
  const results: JsonMap[] = [];
  for (const row of query.data ?? []) {
    try {
      const result = row.provider_payment_id
        ? await applyAsaasPayment(admin, await retrieveAsaasPayment(String(row.provider_payment_id)), { retrieveCanonical: false })
        : await recoverAsaasPaymentByReference(admin, row, 'payment');
      results.push({ ok: true, entity: 'payment_transaction', id: row.id, result: result ?? { not_found: true } });
    } catch (error) {
      await markEntityError(admin, 'payment_transactions', row.id, error);
      results.push({ ok: false, entity: 'payment_transaction', id: row.id, error: readableError(error) });
    }
  }
  return results;
}

async function reconcileTopups(admin: any, limit: number) {
  const query = await admin.from('driver_wallet_topups').select('*')
    .eq('provider', 'asaas')
    .in('status', ['pending', 'processing', 'paid', 'refund_pending', 'partially_refunded', 'refunded', 'expired', 'cancelled'])
    .order('updated_at', { ascending: true })
    .limit(limit);
  if (query.error) throw query.error;
  const results: JsonMap[] = [];
  for (const row of query.data ?? []) {
    try {
      const result = row.asaas_payment_id
        ? await applyAsaasPayment(admin, await retrieveAsaasPayment(String(row.asaas_payment_id)), { retrieveCanonical: false })
        : await recoverAsaasPaymentByReference(admin, row, 'topup');
      results.push({ ok: true, entity: 'driver_wallet_topup', id: row.id, result: result ?? { not_found: true } });
    } catch (error) {
      await markEntityError(admin, 'driver_wallet_topups', row.id, error);
      results.push({ ok: false, entity: 'driver_wallet_topup', id: row.id, error: readableError(error) });
    }
  }
  return results;
}

async function reconcileTransfers(admin: any, limit: number) {
  const query = await admin.from('driver_transfers').select('*')
    .eq('provider', 'asaas')
    .in('status', ['pending', 'processing', 'transferred', 'failed', 'reversed', 'partially_reversed'])
    .order('updated_at', { ascending: true })
    .limit(limit);
  if (query.error) throw query.error;
  const results: JsonMap[] = [];
  for (const row of query.data ?? []) {
    try {
      const result = row.asaas_transfer_id
        ? await applyAsaasTransfer(admin, await retrieveAsaasTransfer(String(row.asaas_transfer_id)), { retrieveCanonical: false })
        : await recoverAsaasTransferByReference(admin, row);
      results.push({ ok: true, entity: 'driver_transfer', id: row.id, result: result ?? { not_found: true } });
    } catch (error) {
      await markEntityError(admin, 'driver_transfers', row.id, error);
      results.push({ ok: false, entity: 'driver_transfer', id: row.id, error: readableError(error) });
    }
  }
  return results;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method === 'GET') {
    const config = asaasConfig();
    return json({
      service: 'financial_reconciliation',
      status: 'online',
      asaas_ready: config.ready,
      webhook_ready: config.webhookReady,
      environment: config.environment,
      backend_version: VERSION,
    }, 200, corsHeaders);
  }
  if (req.method !== 'POST') return json({ error: 'Método não permitido.', backend_version: VERSION }, 405, corsHeaders);

  try {
    const { admin, userClient } = await assertAdmin(req);
    const body = await req.json().catch(() => ({})) as JsonMap;
    const action = String(body.action ?? 'preview').toLowerCase();
    const limit = Math.min(100, Math.max(1, Number(body.limit ?? 25)));
    if (!['preview', 'run'].includes(action)) {
      return json({ error: 'Ação inválida.', backend_version: VERSION }, 400, corsHeaders);
    }

    const before = await integrityReport(userClient, 100);
    if (action === 'preview') {
      return json({ data: { report: before, backend_version: VERSION } }, 200, corsHeaders);
    }

    const config = asaasConfig();
    if (!config.ready) throw new Error('ASAAS_API_KEY não configurada no Supabase.');
    // Sequencial por domínio para não disputar a mesma transação com um
    // webhook que acabou de ser recuperado. Todas as liquidações são idempotentes.
    const webhooks = await reconcileWebhooks(admin, limit);
    const transactions = await reconcileTransactions(admin, limit);
    const topups = await reconcileTopups(admin, limit);
    const transfers = await reconcileTransfers(admin, limit);
    const after = await integrityReport(userClient, 100);
    const all = [...webhooks, ...transactions, ...topups, ...transfers];
    const succeeded = all.filter((item) => item.ok).length;
    const failed = all.filter((item) => !item.ok).length;
    return json({ data: {
      summary: {
        processed: all.length,
        succeeded,
        failed,
        webhooks: webhooks.length,
        transactions: transactions.length,
        wallet_topups: topups.length,
        transfers: transfers.length,
      },
      before,
      after,
      errors: all.filter((item) => !item.ok).slice(0, 50),
      backend_version: VERSION,
    } }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    const message = readableError(error);
    console.error(`[RiderX Financial Reconciliation ${VERSION}]`, error);
    return json({ error: `${message} [backend ${VERSION}]`, backend_version: VERSION }, 500, corsHeaders);
  }
});
