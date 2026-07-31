import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const finalState = [
  'supabase/migrations/030_stage10_20_stripe_connect_only.sql',
  'supabase/migrations/033_stage10_40_stability_pilot.sql',
  'supabase/functions/stripe_payment_webhook/index.ts',
  'supabase/functions/create_payment_checkout/index.ts',
  'supabase/functions/refund_payment/index.ts',
].map((rel) => fs.readFileSync(path.join(root, rel), 'utf8')).join('\n');
const all = [
  finalState,
  fs.readFileSync(path.join(root, 'supabase/migrations/020_stage10_real_payments_early_finish.sql'), 'utf8'),
  fs.readFileSync(path.join(root, 'supabase/migrations/021_stage10_prepayment_and_automatic_refunds.sql'), 'utf8'),
].join('\n');

test('pagamento mantém Stripe como provedor online', () => {
  assert.match(finalState, /payment_provider[^\n]+stripe|provider[^\n]+stripe/i);
  assert.match(finalState, /normalize_stripe_only_provider|stripe_connect_only/i);
  assert.match(finalState, /set\s+payment_provider\s*=\s*case\s+when\s+payment_channel\s*=\s*'online'\s+then\s+'stripe'/i);
  assert.doesNotMatch(finalState, /set\s+payment_provider\s*=\s*'mercado_pago'/i);
});

test('webhook e checkout possuem chaves de idempotência', () => {
  assert.match(all, /idempot/i);
  assert.match(all, /payment_intent|PaymentIntent/i);
  assert.match(all, /webhook/i);
});

test('estorno é tratado como operação persistida', () => {
  assert.match(all, /refund/i);
  assert.match(all, /payment_transactions|refund_transactions|payment_refund/i);
});
