import test from 'node:test';
import assert from 'node:assert/strict';
import { RegressionContext } from '../lib/test_context.mjs';

const enabled = process.env.RIDERX_RUN_E2E === 'true';

test('corrida completa, aceite concorrente e restauração', { skip: !enabled }, async (t) => {
  const ctx = new RegressionContext();
  t.after(() => ctx.cleanup());
  await ctx.seedOperationArea();
  const client = await ctx.createUser('client', 'ride-client');
  const driverA = await ctx.createDriver('driver-a');
  const driverB = await ctx.createDriver('driver-b', { lat: -16.6801, lng: -49.2551 });

  const requested = await client.api.rpc('request_ride_rpc', {
    p_pickup_address: `E2E ${ctx.runId} Origem`,
    p_pickup_lat: -16.6799,
    p_pickup_lng: -49.2550,
    p_destination_address: `E2E ${ctx.runId} Destino`,
    p_destination_lat: -16.6860,
    p_destination_lng: -49.2700,
    p_payment_method: 'cash',
    p_payment_timing: 'postpaid',
    p_payment_channel: 'physical',
    p_city: ctx.city,
    p_vehicle_category: 'x_compact',
    p_estimated_distance_km: 3.2,
    p_estimated_duration_min: 12,
  });
  const requestId = requested?.ride_request?.id;
  assert.ok(requestId);
  assert.equal(requested.ride_request.status, 'searching');
  assert.ok(requested.offers_count >= 2, `Esperava 2 ofertas, recebeu ${requested.offers_count}.`);

  const offersResult = await ctx.admin.rest('ride_offers', {
    query: { ride_request_id: `eq.${requestId}`, status: 'eq.pending', select: '*' },
  });
  const offers = offersResult.data;
  assert.ok(offers.length >= 2);
  const byDriver = new Map(offers.map((offer) => [offer.driver_id, offer]));
  const offerA = byDriver.get(driverA.driverId);
  const offerB = byDriver.get(driverB.driverId);
  assert.ok(offerA && offerB);

  const results = await Promise.allSettled([
    driverA.api.rpc('accept_driver_offer_rpc', { p_ride_offer_id: offerA.id }),
    driverB.api.rpc('accept_driver_offer_rpc', { p_ride_offer_id: offerB.id }),
  ]);
  assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1);
  assert.equal(results.filter((result) => result.status === 'rejected').length, 1);

  const ride = await ctx.getOne('rides', { ride_request_id: `eq.${requestId}` });
  assert.ok(ride?.id);
  assert.equal(ride.status, 'driver_arriving');
  const winner = ride.driver_id === driverA.driverId ? driverA : driverB;

  await t.test('duplo aceite do vencedor é idempotente', async () => {
    const winnerOffer = byDriver.get(winner.driverId);
    const repeated = await winner.api.rpc('accept_driver_offer_rpc', {
      p_ride_offer_id: winnerOffer.id,
    });
    assert.equal(repeated.ride.id, ride.id);
    assert.equal(repeated.idempotent, true);
  });

  await t.test('cliente restaura a corrida ativa', async () => {
    const restored = await client.api.rpc('get_my_active_ride_rpc');
    assert.equal(restored.ride_request.id, requestId);
    assert.equal(restored.ride.id, ride.id);
  });

  await winner.api.rpc('mark_driver_arrived_rpc', { p_ride_id: ride.id });
  const protectedRide = await ctx.getOne('rides', { id: `eq.${ride.id}` }, 'id,boarding_code,status');
  assert.equal(protectedRide.status, 'driver_arrived');
  assert.ok(protectedRide.boarding_code);

  await winner.api.rpc('start_ride_rpc', {
    p_ride_id: ride.id,
    p_boarding_code: protectedRide.boarding_code,
  });
  await winner.api.rpc('update_driver_location_rpc', {
    p_lat: -16.6830,
    p_lng: -49.2620,
    p_bearing: 240,
    p_speed_mps: 8,
    p_accuracy_m: 3,
    p_recorded_at: new Date().toISOString(),
    p_source: 'mapbox_enhanced',
  });

  const stale = await winner.api.rpc('update_driver_location_rpc', {
    p_lat: -16.6810,
    p_lng: -49.2580,
    p_bearing: 200,
    p_speed_mps: 5,
    p_accuracy_m: 10,
    p_recorded_at: new Date(Date.now() - 5 * 60_000).toISOString(),
    p_source: 'geolocator_fallback',
  });
  assert.equal(stale.ignored, true);
  assert.equal(stale.reason, 'stale_location');

  const finished = await winner.api.rpc('finish_ride_rpc', {
    p_ride_id: ride.id,
    p_distance_km: 3.4,
    p_duration_min: 13,
    p_finish_lat: -16.6860,
    p_finish_lng: -49.2700,
    p_finish_reason_code: 'client_requested',
    p_finish_reason_text: null,
  });
  assert.equal(finished.ride.status, 'completed');

  const restoredAfter = await client.api.rpc('get_my_active_ride_rpc');
  assert.equal(restoredAfter.ride_request, null);
  const history = await client.api.rpc('get_my_ride_history_rpc');
  assert.ok(Array.isArray(history.items));
  assert.ok(history.items.some((item) => item.id === ride.id || item.ride_request_id === requestId));
});
