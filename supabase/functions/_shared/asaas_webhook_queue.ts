import {
  applyAsaasPayment,
  applyAsaasTransfer,
  FINANCIAL_BACKEND_VERSION,
  UnmatchedAsaasEventError,
} from './asaas_reconciliation.ts';

type JsonMap = Record<string, any>;

function readableError(error: unknown) {
  if (error instanceof Error && error.message.trim()) return error.message.trim();
  if (error && typeof error === 'object') {
    const value = error as JsonMap;
    for (const key of ['message', 'description', 'details', 'hint', 'error']) {
      if (typeof value[key] === 'string' && value[key].trim()) return value[key].trim();
    }
    try {
      const encoded = JSON.stringify(error);
      if (encoded && encoded !== '{}') return encoded;
    } catch (_) { /* fallback */ }
  }
  return String(error ?? 'Falha desconhecida na conciliação Asaas.');
}

function nextRetry(attempt: number) {
  const minutes = Math.min(60, Math.max(1, 2 ** Math.min(6, Math.max(0, attempt - 1))));
  return new Date(Date.now() + minutes * 60_000).toISOString();
}

export async function processAsaasWebhookRow(admin: any, rowInput: JsonMap) {
  const loaded = rowInput.payload
    ? { data: rowInput, error: null }
    : await admin.from('payment_webhook_events').select('*').eq('id', rowInput.id).single();
  if (loaded.error) throw loaded.error;
  const row = loaded.data as JsonMap;
  if (row.processed_at || ['processed', 'ignored'].includes(String(row.processing_status ?? ''))) {
    return { ok: true, duplicate: true, row_id: row.id };
  }
  const processingStartedAt = new Date(String(row.processing_started_at ?? '')).getTime();
  const processingIsFresh = String(row.processing_status ?? '') === 'processing'
    && Number.isFinite(processingStartedAt)
    && processingStartedAt > Date.now() - 90_000;
  if (processingIsFresh) {
    return { ok: true, busy: true, row_id: row.id };
  }

  const attempts = Number(row.processing_attempts ?? 0) + 1;
  const now = new Date().toISOString();
  const claim = await admin.from('payment_webhook_events').update({
    processing_status: 'processing',
    processing_attempts: attempts,
    processing_started_at: now,
    last_attempt_at: now,
    next_retry_at: null,
    updated_at: now,
  }).eq('id', row.id);
  if (claim.error) throw claim.error;

  const event = (row.payload ?? {}) as JsonMap;
  const eventType = String(event.event ?? row.event_type ?? '').trim().toUpperCase();
  try {
    let result: JsonMap;
    if (eventType.startsWith('PAYMENT_') && event.payment?.id) {
      result = await applyAsaasPayment(admin, event.payment, { retrieveCanonical: true });
    } else if (eventType.startsWith('TRANSFER_') && event.transfer?.id) {
      result = await applyAsaasTransfer(admin, event.transfer, { retrieveCanonical: true });
    } else {
      const ignored = await admin.from('payment_webhook_events').update({
        processing_status: 'ignored',
        processed_at: now,
        processing_error: `Evento ignorado pelo Rider X: ${eventType || 'sem_tipo'}`,
        updated_at: now,
      }).eq('id', row.id);
      if (ignored.error) throw ignored.error;
      return { ok: true, ignored: true, row_id: row.id, event_type: eventType };
    }

    const completed = await admin.from('payment_webhook_events').update({
      processing_status: 'processed',
      processed_at: new Date().toISOString(),
      processing_error: null,
      next_retry_at: null,
      updated_at: new Date().toISOString(),
    }).eq('id', row.id);
    if (completed.error) throw completed.error;
    return { ok: true, row_id: row.id, event_type: eventType, result };
  } catch (error) {
    const unmatched = error instanceof UnmatchedAsaasEventError;
    const exhausted = attempts >= 12;
    const status = exhausted ? 'dead_letter' : unmatched ? 'unmatched' : 'retry';
    const message = readableError(error).slice(0, 1000);
    const failed = await admin.from('payment_webhook_events').update({
      processing_status: status,
      processing_error: message,
      next_retry_at: exhausted ? null : nextRetry(attempts),
      updated_at: new Date().toISOString(),
    }).eq('id', row.id);
    if (failed.error) console.error(`[RiderX Financial ${FINANCIAL_BACKEND_VERSION}] falha ao registrar retentativa`, failed.error);
    return { ok: false, row_id: row.id, event_type: eventType, status, error: message };
  }
}
