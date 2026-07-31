import test from 'node:test';
import assert from 'node:assert/strict';
import { RegressionContext } from '../lib/test_context.mjs';

const enabled = process.env.RIDERX_RUN_E2E === 'true';

test('carteira: taxa física, bloqueio e regularização idempotente', { skip: !enabled }, async (t) => {
  const ctx = new RegressionContext();
  t.after(() => ctx.cleanup());
  await ctx.seedOperationArea();

  await ctx.admin.rest('platform_operation_settings', {
    method: 'PATCH',
    query: { id: 'eq.1' },
    body: {
      driver_wallet_enabled: true,
      driver_wallet_warning_limit: 0.5,
      driver_wallet_negative_limit: 1,
      driver_wallet_topup_min_amount: 0.5,
      driver_wallet_auto_recovery: false,
      driver_wallet_pix_enabled: true,
      driver_wallet_boleto_enabled: true,
    },
    returning: true,
  });

  const client = await ctx.createUser('client', 'wallet-client');
  const driver = await ctx.createDriver('wallet-driver');

  const requested = await client.api.rpc('request_ride_rpc', {
    p_pickup_address: `E2E ${ctx.runId} Wallet Origem`,
    p_pickup_lat: -16.6799,
    p_pickup_lng: -49.2550,
    p_destination_address: `E2E ${ctx.runId} Wallet Destino`,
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

  const offers = await ctx.admin.rest('ride_offers', {
    query: {
      ride_request_id: `eq.${requestId}`,
      driver_id: `eq.${driver.driverId}`,
      status: 'eq.pending',
      select: '*',
      limit: 1,
    },
  });
  const offer = offers.data?.[0];
  assert.ok(offer?.id);

  const accepted = await driver.api.rpc('accept_driver_offer_rpc', {
    p_ride_offer_id: offer.id,
  });
  const rideId = accepted?.ride?.id;
  assert.ok(rideId);

  await driver.api.rpc('mark_driver_arrived_rpc', { p_ride_id: rideId });
  const protectedRide = await ctx.getOne('rides', { id: `eq.${rideId}` }, 'id,boarding_code');
  await driver.api.rpc('start_ride_rpc', {
    p_ride_id: rideId,
    p_boarding_code: protectedRide.boarding_code,
  });
  await driver.api.rpc('update_driver_location_rpc', {
    p_lat: -16.6860,
    p_lng: -49.2700,
    p_bearing: 220,
    p_speed_mps: 7,
    p_accuracy_m: 3,
    p_recorded_at: new Date().toISOString(),
    p_source: 'mapbox_enhanced',
  });
  await driver.api.rpc('finish_ride_rpc', {
    p_ride_id: rideId,
    p_distance_km: 3.4,
    p_duration_min: 13,
    p_finish_lat: -16.6860,
    p_finish_lng: -49.2700,
    p_finish_reason_code: 'client_requested',
    p_finish_reason_text: null,
  });

  await driver.api.rpc('confirm_driver_payment_rpc', {
    p_ride_id: rideId,
    p_receipt_reference: null,
    p_confirmation_note: 'E2E carteira',
  });

  const ride = await ctx.getOne('rides', { id: `eq.${rideId}` }, 'id,platform_fee,payment_status');
  assert.equal(ride.payment_status, 'paid');
  assert.ok(Number(ride.platform_fee) >= 1);

  const wallet = await ctx.getOne('driver_wallets', { driver_id: `eq.${driver.driverId}` });
  assert.equal(wallet.status, 'blocked');
  assert.equal(Number(wallet.balance), -Number(ride.platform_fee));

  const entries = await ctx.admin.rest('driver_wallet_entries', {
    query: {
      driver_id: `eq.${driver.driverId}`,
      ride_id: `eq.${rideId}`,
      entry_type: 'eq.physical_platform_fee',
      select: '*',
    },
  });
  assert.equal(entries.data.length, 1);

  const driverRow = await ctx.getOne('drivers', { id: `eq.${driver.driverId}` }, 'id,is_online');
  assert.equal(driverRow.is_online, false);

  // Repetir a confirmação não pode duplicar a taxa.
  const repeated = await driver.api.rpc('confirm_driver_payment_rpc', {
    p_ride_id: rideId,
    p_receipt_reference: null,
    p_confirmation_note: 'E2E carteira repetida',
  });
  assert.equal(repeated.duplicate, true);
  const repeatedEntries = await ctx.admin.rest('driver_wallet_entries', {
    query: {
      driver_id: `eq.${driver.driverId}`,
      ride_id: `eq.${rideId}`,
      entry_type: 'eq.physical_platform_fee',
      select: 'id',
    },
  });
  assert.equal(repeatedEntries.data.length, 1);

  const debt = Math.abs(Number(wallet.balance));
  const topupResult = await driver.api.rpc('create_driver_wallet_topup_rpc', {
    p_method: 'pix',
    p_amount: debt,
    p_idempotency_key: `e2e-wallet-topup:${ctx.runId}`,
  });
  const topupId = topupResult?.topup?.id;
  assert.ok(topupId);

  const settled = await ctx.admin.rpc('settle_driver_wallet_topup_rpc', {
    p_topup_id: topupId,
    p_provider_payment_id: `pi_e2e_${ctx.runId}`,
    p_paid_amount: debt,
  });
  assert.equal(settled.duplicate, false);

  const duplicateSettlement = await ctx.admin.rpc('settle_driver_wallet_topup_rpc', {
    p_topup_id: topupId,
    p_provider_payment_id: `pi_e2e_${ctx.runId}`,
    p_paid_amount: debt,
  });
  assert.equal(duplicateSettlement.duplicate, true);

  const regular = await ctx.getOne('driver_wallets', { driver_id: `eq.${driver.driverId}` });
  assert.equal(Number(regular.balance), 0);
  assert.equal(regular.status, 'normal');

  const topupEntries = await ctx.admin.rest('driver_wallet_entries', {
    query: {
      driver_id: `eq.${driver.driverId}`,
      entry_type: 'eq.topup_payment',
      select: 'id',
    },
  });
  assert.equal(topupEntries.data.length, 1);
});
