import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');
const queue = read('supabase/migrations/035_hotfix_10_40_32_queued_rides_real_offer_map.sql');
const scheduled = read('supabase/migrations/038_hotfix_10_40_37_scheduled_rides_passengers_route_refresh.sql');
const stability = read('supabase/migrations/033_stage10_40_stability_pilot.sql');
const location = read('supabase/migrations/034_hotfix_10_40_29_native_navigation_telemetry.sql');

test('aceite é concorrente, bloqueado e idempotente', () => {
  assert.match(queue, /where\s+rr\.id\s*=\s*v_offer\.ride_request_id\s+for\s+update/i);
  assert.match(queue, /if\s+v_offer\.status\s*=\s*'accepted'/i);
  assert.match(queue, /'idempotent',\s*true/i);
  assert.match(queue, /where\s+rr\.id\s*=\s*v_offer\.ride_request_id[\s\S]+v_request\.status\s*<>\s*'searching'/i);
  assert.match(queue, /set\s+status\s*=\s*case\s+when\s+id\s*=\s*v_offer\.id\s+then\s+'accepted'\s+else\s+'expired'/i);
});

test('restauração aceita estados de busca, fila e corrida', () => {
  assert.match(queue, /get_my_active_ride_rpc/i);
  for (const status of ['searching', 'queued', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress']) {
    assert.match(queue, new RegExp(`'${status}'`, 'i'));
  }
});

test('agendamento não ocupa trava ativa e possui janela segura', () => {
  assert.match(scheduled, /where\s+status\s+in\s*\([\s\S]*'awaiting_payment'[\s\S]*'in_progress'[\s\S]*\)/i);
  assert.match(scheduled, /at least 20 minutes|p_scheduled_for\s*<\s*now\(\)\s*\+\s*interval\s*'20 minutes'/i);
  assert.match(scheduled, /90 days/i);
  assert.match(scheduled, /process_scheduled_rides|schedule_status/i);
});

test('localização rejeita leitura atrasada e fora de ordem', () => {
  assert.match(location, /stale_location/i);
  assert.match(location, /out_of_order_location/i);
  assert.match(location, /mapbox_enhanced/i);
});

test('finalização exige localização e motivo', () => {
  assert.match(stability, /Não foi possível validar sua localização/i);
  assert.match(stability, /v_reason_code\s+not\s+in\s*\('client_requested',\s*'other'\)/i);
  assert.match(stability, /distance_to_destination/i);
});
