import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');
const migration = read('supabase/migrations/036_hotfix_10_40_35_client_route_editing_pickup_candidates.sql');
const edge = read('supabase/functions/update_ride_route/index.ts');
const all = `${migration}\n${edge}`;

test('alteração de rota usa revisão monotônica e aplicação transacional', () => {
  assert.match(migration, /route_revision\s+integer\s+not\s+null\s+default\s+0/i);
  assert.match(migration, /route_revision\s*=\s*route_revision\s*\+\s*1/i);
  assert.match(migration, /for\s+update/i);
});

test('alteração aceita somente estados compatíveis com corrida ativa', () => {
  for (const status of [
    'awaiting_payment', 'searching', 'queued', 'accepted',
    'driver_arriving', 'driver_arrived', 'in_progress',
  ]) {
    assert.match(all, new RegExp(`['\"]${status}['\"]`, 'i'));
  }
  assert.doesNotMatch(edge, /const\s+allowed\s*=\s*\[[^\]]*['\"]completed['\"]/i);
});

test('diferença financeira distingue cobrança adicional e estorno', () => {
  assert.match(migration, /additional_charge_amount\s+numeric/i);
  assert.match(migration, /refund_amount\s+numeric/i);
  assert.match(all, /payment_purpose[^\n]+route_adjustment/i);
  assert.match(edge, /additionalCharge\s*>\s*0\s*\?\s*['\"]awaiting_payment['\"]/i);
  assert.match(edge, /refundAmount\s*>\s*0\s*\?\s*['\"]refund_processing['\"]/i);
});

test('cobrança, estorno e repasse usam idempotência vinculada à alteração', () => {
  assert.match(edge, /idempotencyKey/i);
  assert.match(edge, /ride-route-change:\$\{change\.id\}/i);
  assert.match(edge, /replace-unpaid-route-\$\{request\.id\}-\$\{request\.route_revision/i);
  assert.match(edge, /payment_processing|refund_processing|applying/i);
});
