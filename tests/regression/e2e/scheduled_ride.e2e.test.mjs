import test from 'node:test';
import assert from 'node:assert/strict';
import { RegressionContext } from '../lib/test_context.mjs';

const enabled = process.env.RIDERX_RUN_E2E === 'true';

test('agendamento, histórico e cancelamento seguro', { skip: !enabled }, async (t) => {
  const ctx = new RegressionContext();
  t.after(() => ctx.cleanup());
  await ctx.seedOperationArea();
  const client = await ctx.createUser('client', 'scheduled-client');
  const scheduledFor = new Date(Date.now() + 60 * 60_000).toISOString();

  const result = await client.api.rpc('create_scheduled_ride_rpc', {
    p_pickup_address: `E2E ${ctx.runId} Agenda Origem`,
    p_pickup_lat: -16.6799,
    p_pickup_lng: -49.2550,
    p_destination_address: `E2E ${ctx.runId} Agenda Destino`,
    p_destination_lat: -16.6860,
    p_destination_lng: -49.2700,
    p_payment_method: 'cash',
    p_payment_timing: 'postpaid',
    p_payment_channel: 'physical',
    p_city: ctx.city,
    p_vehicle_category: 'x_compact',
    p_estimated_distance_km: 3.2,
    p_estimated_duration_min: 12,
    p_scheduled_for: scheduledFor,
    p_passenger_name: 'Passageiro E2E',
    p_passenger_phone: '62999999999',
  });
  const request = result.ride_request;
  assert.equal(request.status, 'scheduled');
  assert.equal(request.schedule_status, 'scheduled');
  assert.equal(request.passenger_name, 'Passageiro E2E');

  const list = await client.api.rpc('list_my_scheduled_rides_rpc');
  assert.ok(Array.isArray(list));
  assert.ok(list.some((item) => item.id === request.id));

  await ctx.admin.rpc('respond_scheduled_ride_rpc', {
    p_ride_request_id: request.id,
    p_client_id: client.id,
    p_keep: false,
  });
  const cancelled = await ctx.getOne('ride_requests', { id: `eq.${request.id}` });
  assert.equal(cancelled.status, 'cancelled');
  assert.equal(cancelled.schedule_status, 'declined');
  assert.equal(cancelled.schedule_confirmation_status, 'declined');
});
