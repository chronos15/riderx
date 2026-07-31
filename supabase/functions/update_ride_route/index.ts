import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { stripeForm, stripeRequest } from '../_shared/stripe.ts';

const VERSION = '10.40.35';
type JsonMap = Record<string, any>;

type RouteEstimate = {
  distanceKm: number;
  durationMin: number;
  geometry: number[][];
};

function coordinate(value: unknown, label: string, min: number, max: number) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed < min || parsed > max) {
    throw new Response(JSON.stringify({ error: `${label} inválida.` }), {
      status: 400,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  return parsed;
}

function money(value: unknown) {
  return Math.round((Number(value ?? 0) + Number.EPSILON) * 100) / 100;
}

async function routeEstimate(
  pickupLat: number,
  pickupLng: number,
  destinationLat: number,
  destinationLng: number,
): Promise<RouteEstimate> {
  const token = (Deno.env.get('MAPBOX_ACCESS_TOKEN') ?? Deno.env.get('MAPBOX_PUBLIC_TOKEN') ?? '').trim();
  if (!token) throw new Error('MAPBOX_ACCESS_TOKEN não configurado no Supabase.');
  const coordinates = `${pickupLng},${pickupLat};${destinationLng},${destinationLat}`;
  const url = new URL(`https://api.mapbox.com/directions/v5/mapbox/driving-traffic/${coordinates}`);
  url.searchParams.set('access_token', token);
  url.searchParams.set('alternatives', 'false');
  url.searchParams.set('geometries', 'geojson');
  url.searchParams.set('overview', 'full');
  url.searchParams.set('steps', 'false');
  url.searchParams.set('language', 'pt-BR');
  const response = await fetch(url, { headers: { Accept: 'application/json' }, signal: AbortSignal.timeout(13000) });
  const payload = await response.json().catch(() => ({})) as JsonMap;
  const route = payload.routes?.[0];
  const distance = Number(route?.distance);
  const duration = Number(route?.duration);
  const geometry = Array.isArray(route?.geometry?.coordinates) ? route.geometry.coordinates : [];
  if (!response.ok || payload.code !== 'Ok' || !Number.isFinite(distance) || !Number.isFinite(duration)) {
    throw new Error(payload.message || `Não foi possível calcular a nova rota (${response.status}).`);
  }
  return {
    distanceKm: Math.max(.1, Math.round(distance) / 1000),
    durationMin: Math.max(1, Math.ceil(duration / 60)),
    geometry,
  };
}

async function netPaidTotal(admin: any, requestId: string) {
  const { data, error } = await admin.from('payment_transactions')
    .select('amount,refunded_amount,status')
    .eq('ride_request_id', requestId)
    .eq('provider', 'stripe')
    .in('payment_purpose', ['ride_fare', 'route_adjustment'])
    .in('status', ['approved', 'partially_refunded']);
  if (error) throw error;
  return money((data ?? []).reduce((sum: number, row: JsonMap) =>
    sum + money(row.amount) - money(row.refunded_amount), 0));
}

function refundsForRouteChange(transactions: JsonMap[], routeChangeId: string) {
  const refunds: JsonMap[] = [];
  for (const transaction of transactions) {
    const raw = transaction.raw_response && typeof transaction.raw_response === 'object'
      ? transaction.raw_response
      : {};
    const items = Array.isArray(raw.route_change_refunds)
      ? raw.route_change_refunds
      : [];
    for (const providerRefund of items) {
      if (String(providerRefund?.metadata?.route_change_id ?? '') !== routeChangeId) continue;
      const amount = money(Number(providerRefund?.amount ?? 0) / 100);
      if (amount <= 0) continue;
      refunds.push({
        transaction_id: transaction.id,
        amount,
        provider_refund: providerRefund,
      });
    }
  }
  return refunds;
}

async function refundRouteDifference(admin: any, requestId: string, routeChangeId: string, amount: number) {
  const { data, error } = await admin.from('payment_transactions')
    .select('*')
    .eq('ride_request_id', requestId)
    .eq('provider', 'stripe')
    .in('payment_purpose', ['ride_fare', 'route_adjustment'])
    .in('status', ['approved', 'partially_refunded'])
    .order('created_at', { ascending: false });
  if (error) throw error;

  const transactions = (data ?? []) as JsonMap[];
  const refunds = refundsForRouteChange(transactions, routeChangeId);
  const alreadyRefunded = money(refunds.reduce(
    (sum: number, item: JsonMap) => sum + money(item.amount),
    0,
  ));
  let remaining = money(Math.max(0, money(amount) - alreadyRefunded));

  for (const transaction of transactions) {
    if (remaining <= 0) break;
    const paid = money(transaction.amount);
    const refunded = money(transaction.refunded_amount);
    const available = money(paid - refunded);
    if (available <= 0 || !transaction.provider_payment_id) continue;
    const current = money(Math.min(remaining, available));
    const providerRefund = await stripeRequest<JsonMap>(
      '/v1/refunds',
      {
        method: 'POST',
        body: stripeForm({
          payment_intent: transaction.provider_payment_id,
          amount: Math.round(current * 100),
          reverse_transfer: false,
          'metadata[transaction_id]': transaction.id,
          'metadata[route_change_id]': routeChangeId,
          'metadata[reason]': 'ride_route_recalculation',
        }),
      },
      `route-refund-${routeChangeId}-${transaction.id}-${Math.round(current * 100)}`,
    );
    const nextRefunded = money(refunded + current);
    const nextStatus = nextRefunded >= paid ? 'refunded' : 'partially_refunded';
    const raw = transaction.raw_response && typeof transaction.raw_response === 'object'
      ? transaction.raw_response
      : {};
    const update = await admin.from('payment_transactions').update({
      status: nextStatus,
      refunded_amount: nextRefunded,
      refunded_at: new Date().toISOString(),
      raw_response: { ...raw, route_change_refunds: [...(raw.route_change_refunds ?? []), providerRefund] },
      updated_at: new Date().toISOString(),
    }).eq('id', transaction.id);
    if (update.error) throw update.error;
    refunds.push({ transaction_id: transaction.id, amount: current, provider_refund: providerRefund });
    remaining = money(remaining - current);
  }
  if (remaining > 0) throw new Error('Não foi possível localizar saldo suficiente para o estorno parcial.');
  return refunds;
}

async function notifyDriver(admin: any, requestId: string, rideId: string | null, change: JsonMap) {
  const recipients = await rideRecipients(rideId, requestId);
  if (!recipients.driverUserId) return;
  await sendPushToUsers(
    [{ userId: recipients.driverUserId, appType: 'driver' }],
    {
      eventType: 'ride_route_changed',
      kind: 'ride_update',
      title: change.change_type === 'pickup' ? 'Ponto de embarque alterado' : 'Destino da corrida alterado',
      body: 'A rota e o valor foram recalculados. Abra a corrida para atualizar a navegação.',
      data: {
        screen: 'active_ride',
        ride_request_id: requestId,
        ride_id: rideId,
        route_change_id: change.id,
        change_type: change.change_type,
      },
      idempotencyKey: `ride-route-change:${change.id}:driver`,
      channelId: 'ride_updates',
    },
  );
}


async function resumeRouteChange(admin: any, userId: string, change: JsonMap) {
  const routeChangeId = String(change.id ?? '');
  const requestId = String(change.ride_request_id ?? '');
  const rideId = change.ride_id ? String(change.ride_id) : null;
  const additionalCharge = money(change.additional_charge_amount);
  const refundAmount = money(change.refund_amount);

  let transaction: JsonMap | null = null;
  if (additionalCharge > 0) {
    const txResult = await admin.from('payment_transactions').select('*')
      .eq('route_change_id', routeChangeId)
      .eq('payment_purpose', 'route_adjustment')
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (txResult.error) throw txResult.error;
    transaction = txResult.data as JsonMap | null;
    if (transaction?.status !== 'approved') {
      return {
        route_change: change,
        requires_payment: true,
        applied: false,
        old_price: money(change.old_price),
        new_price: money(change.new_price),
        price_delta: money(change.price_delta),
        backend_version: VERSION,
      };
    }
  }

  const applying = await admin.from('ride_route_changes').update({
    status: refundAmount > 0 ? 'refund_processing' : 'applying',
    failure_reason: null,
    updated_at: new Date().toISOString(),
  }).eq('id', routeChangeId)
    .in('status', ['created', 'awaiting_payment', 'payment_processing', 'refund_processing', 'applying', 'cancelled'])
    .select('*')
    .maybeSingle();
  if (applying.error) throw applying.error;
  const effectiveChange = (applying.data ?? change) as JsonMap;

  let refunds: JsonMap[] = [];
  if (refundAmount > 0) {
    refunds = await refundRouteDifference(admin, requestId, routeChangeId, refundAmount);
  }

  const applied = await admin.rpc('apply_ride_route_change_rpc', {
    p_route_change_id: routeChangeId,
    p_client_id: userId,
    p_transaction_id: transaction?.id ?? null,
    p_provider_refund_ids: refunds,
  });
  if (applied.error) throw applied.error;
  await notifyDriver(admin, requestId, rideId, effectiveChange);
  return {
    ...applied.data,
    requires_payment: false,
    applied: true,
    refund_amount: refundAmount,
    refunds,
    old_price: money(change.old_price),
    new_price: money(change.new_price),
    price_delta: money(change.price_delta),
    backend_version: VERSION,
  };
}

async function cancelPendingRouteChange(admin: any, userId: string, routeChangeId: string) {
  const changeResult = await admin.from('ride_route_changes').select('*')
    .eq('id', routeChangeId).eq('client_id', userId).maybeSingle();
  if (changeResult.error) throw changeResult.error;
  const change = changeResult.data as JsonMap | null;
  if (!change) throw new Error('Alteração de rota não encontrada.');
  if (change.status === 'applied') throw new Error('A alteração já foi aplicada.');
  if (money(change.refund_amount) > 0 &&
      ['refund_processing', 'applying'].includes(String(change.status))) {
    const resumed = await resumeRouteChange(admin, userId, change);
    return resumed.route_change ?? change;
  }
  const txResult = await admin.from('payment_transactions').select('*')
    .eq('route_change_id', routeChangeId)
    .order('created_at', { ascending: false }).limit(1).maybeSingle();
  if (txResult.error) throw txResult.error;
  const transaction = txResult.data as JsonMap | null;
  if (transaction?.status === 'approved') {
    const applied = await admin.rpc('apply_ride_route_change_rpc', {
      p_route_change_id: routeChangeId,
      p_client_id: userId,
      p_transaction_id: transaction.id,
      p_provider_refund_ids: [],
    });
    if (applied.error) throw applied.error;
    await notifyDriver(
      admin,
      String(change.ride_request_id ?? ''),
      change.ride_id ? String(change.ride_id) : null,
      change,
    );
    return applied.data?.route_change ?? change;
  }
  if (transaction?.provider_payment_id && ['pending', 'in_process'].includes(String(transaction.status))) {
    try {
      await stripeRequest(
        `/v1/payment_intents/${encodeURIComponent(String(transaction.provider_payment_id))}/cancel`,
        { method: 'POST', body: '' },
        `cancel-route-change-${routeChangeId}`,
      );
    } catch (_) {
      // O webhook ainda pode confirmar o estado final; a rota só aplica com pagamento aprovado.
    }
  }
  if (transaction?.id) {
    await admin.from('payment_transactions').update({
      status: 'cancelled',
      status_detail: 'route_change_cancelled_by_client',
      updated_at: new Date().toISOString(),
    }).eq('id', transaction.id);
  }
  const updated = await admin.from('ride_route_changes').update({
    status: 'cancelled',
    failure_reason: null,
    updated_at: new Date().toISOString(),
  }).eq('id', routeChangeId).select('*').single();
  if (updated.error) throw updated.error;
  return updated.data;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase, user } = await assertUser(req);
    const admin = createAdminClient();
    const body = await req.json().catch(() => ({})) as JsonMap;
    if (String(body.action ?? '') === 'cancel') {
      const routeChangeId = String(body.route_change_id ?? '').trim();
      if (!routeChangeId) return json({ error: 'Informe a alteração de rota.' }, 400, corsHeaders);
      const cancelled = await cancelPendingRouteChange(admin, user.id, routeChangeId);
      const finalStatus = String(cancelled?.status ?? '');
      return json({ data: {
        route_change: cancelled,
        cancelled: finalStatus === 'cancelled',
        applied: finalStatus === 'applied',
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }
    const changeType = String(body.change_type ?? '').trim().toLowerCase();
    if (!['pickup', 'destination', 'both'].includes(changeType)) {
      return json({ error: 'Tipo de alteração inválido.' }, 400, corsHeaders);
    }

    const activeResult = await supabase.rpc('get_my_active_ride_rpc');
    if (activeResult.error) throw activeResult.error;
    const request = activeResult.data?.ride_request as JsonMap | undefined;
    const ride = activeResult.data?.ride as JsonMap | undefined;
    if (!request?.id) return json({ error: 'Nenhuma corrida ativa encontrada.' }, 404, corsHeaders);
    const status = String(ride?.status ?? request.status ?? '');
    const allowed = ['awaiting_payment', 'searching', 'queued', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress'];
    if (!allowed.includes(status)) return json({ error: 'Esta corrida não aceita alteração de rota.' }, 409, corsHeaders);
    if (['pickup', 'both'].includes(changeType) && (status === 'in_progress' || ride?.boarding_confirmed_at)) {
      return json({ error: 'A origem só pode ser alterada antes do embarque.' }, 409, corsHeaders);
    }

    const pendingResult = await admin.from('ride_route_changes').select('*')
      .eq('ride_request_id', request.id)
      .eq('client_id', user.id)
      .in('status', [
        'created', 'awaiting_payment', 'payment_processing',
        'refund_processing', 'applying',
      ])
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (pendingResult.error) throw pendingResult.error;
    if (pendingResult.data) {
      const resumed = await resumeRouteChange(admin, user.id, pendingResult.data as JsonMap);
      return json({ data: resumed }, 200, corsHeaders);
    }

    const oldPickupLat = Number(request.pickup_lat);
    const oldPickupLng = Number(request.pickup_lng);
    const oldDestinationLat = Number(request.destination_lat);
    const oldDestinationLng = Number(request.destination_lng);
    const pickupLat = ['pickup', 'both'].includes(changeType)
      ? coordinate(body.pickup_lat, 'Latitude da origem', -90, 90)
      : oldPickupLat;
    const pickupLng = ['pickup', 'both'].includes(changeType)
      ? coordinate(body.pickup_lng, 'Longitude da origem', -180, 180)
      : oldPickupLng;
    const destinationLat = ['destination', 'both'].includes(changeType)
      ? coordinate(body.destination_lat, 'Latitude do destino', -90, 90)
      : oldDestinationLat;
    const destinationLng = ['destination', 'both'].includes(changeType)
      ? coordinate(body.destination_lng, 'Longitude do destino', -180, 180)
      : oldDestinationLng;
    const pickupAddress = ['pickup', 'both'].includes(changeType)
      ? String(body.pickup_address ?? '').trim()
      : String(request.pickup_address ?? '');
    const destinationAddress = ['destination', 'both'].includes(changeType)
      ? String(body.destination_address ?? '').trim()
      : String(request.destination_address ?? '');
    if (!pickupAddress || !destinationAddress) return json({ error: 'Informe o novo endereço.' }, 400, corsHeaders);

    const route = await routeEstimate(pickupLat, pickupLng, destinationLat, destinationLng);
    const fareResult = await admin.rpc('calculate_ride_options_rpc', {
      p_pickup_lat: pickupLat,
      p_pickup_lng: pickupLng,
      p_destination_lat: destinationLat,
      p_destination_lng: destinationLng,
      p_city: null,
      p_distance_km: route.distanceKm,
      p_duration_min: route.durationMin,
    });
    if (fareResult.error) throw fareResult.error;
    if (fareResult.data?.serviceable === false) {
      return json({ error: fareResult.data?.message ?? 'A nova rota está fora da área de atendimento.' }, 409, corsHeaders);
    }
    const category = String(request.vehicle_category ?? ride?.vehicle_category ?? 'x_compact');
    const quote = (fareResult.data?.options ?? []).find((item: JsonMap) => String(item.code) === category);
    if (!quote) return json({ error: 'A modalidade escolhida não atende a nova rota.' }, 409, corsHeaders);

    const oldPrice = money(request.estimated_price ?? ride?.final_price);
    const newPrice = money(quote.estimated_price);
    const delta = money(newPrice - oldPrice);
    const online = String(request.payment_channel ?? ride?.payment_channel) === 'online' &&
      String(request.payment_timing ?? ride?.payment_timing) === 'prepaid';
    const paidTotal = online ? await netPaidTotal(admin, String(request.id)) : 0;
    const initialUnpaid = online && paidTotal <= 0 && status === 'awaiting_payment';
    const additionalCharge = online && !initialUnpaid && delta > 0 ? delta : 0;
    const refundAmount = online && !initialUnpaid && delta < 0 ? Math.min(Math.abs(delta), paidTotal) : 0;

    if (initialUnpaid) {
      const oldPending = await admin.from('payment_transactions').select('*')
        .eq('ride_request_id', request.id)
        .eq('payment_purpose', 'ride_fare')
        .in('status', ['pending', 'in_process'])
        .order('created_at', { ascending: false }).limit(1).maybeSingle();
      if (oldPending.error) throw oldPending.error;
      if (oldPending.data?.provider_payment_id) {
        try {
          await stripeRequest(
            `/v1/payment_intents/${encodeURIComponent(String(oldPending.data.provider_payment_id))}/cancel`,
            { method: 'POST', body: '' },
            `replace-unpaid-route-${request.id}-${request.route_revision ?? 0}`,
          );
        } catch (_) {}
      }
      if (oldPending.data?.id) {
        await admin.from('payment_transactions').update({
          status: 'cancelled',
          status_detail: 'route_changed_before_initial_payment',
          updated_at: new Date().toISOString(),
        }).eq('id', oldPending.data.id);
      }
    }

    const inserted = await admin.from('ride_route_changes').insert({
      ride_request_id: request.id,
      ride_id: ride?.id ?? null,
      client_id: user.id,
      change_type: changeType,
      status: additionalCharge > 0 ? 'awaiting_payment' : refundAmount > 0 ? 'refund_processing' : 'created',
      previous_status: status,
      old_pickup_address: request.pickup_address,
      old_pickup_lat: oldPickupLat,
      old_pickup_lng: oldPickupLng,
      new_pickup_address: pickupAddress,
      new_pickup_lat: pickupLat,
      new_pickup_lng: pickupLng,
      old_destination_address: request.destination_address,
      old_destination_lat: oldDestinationLat,
      old_destination_lng: oldDestinationLng,
      new_destination_address: destinationAddress,
      new_destination_lat: destinationLat,
      new_destination_lng: destinationLng,
      old_distance_km: request.estimated_distance_km ?? ride?.distance_km,
      old_duration_min: request.estimated_duration_min ?? ride?.duration_min,
      new_distance_km: route.distanceKm,
      new_duration_min: route.durationMin,
      old_price: oldPrice,
      new_price: newPrice,
      price_delta: delta,
      additional_charge_amount: additionalCharge,
      refund_amount: refundAmount,
      payment_method: request.payment_method ?? ride?.payment_method,
      payment_timing: request.payment_timing ?? ride?.payment_timing,
      payment_channel: request.payment_channel ?? ride?.payment_channel,
      route_geometry: route.geometry,
      fare_snapshot: quote,
    }).select('*').single();
    if (inserted.error) {
      if (inserted.error.code === '23505') {
        return json({ error: 'Já existe uma alteração de rota em processamento.' }, 409, corsHeaders);
      }
      throw inserted.error;
    }
    const change = inserted.data as JsonMap;

    if (additionalCharge > 0) {
      return json({ data: {
        route_change: change,
        requires_payment: true,
        applied: false,
        old_price: oldPrice,
        new_price: newPrice,
        price_delta: delta,
        backend_version: VERSION,
      } }, 200, corsHeaders);
    }

    try {
      const resumed = await resumeRouteChange(admin, user.id, change);
      return json({ data: resumed }, 200, corsHeaders);
    } catch (error) {
      await admin.from('ride_route_changes').update({
        failure_reason: error instanceof Error ? error.message : String(error),
        updated_at: new Date().toISOString(),
      }).eq('id', change.id);
      throw error;
    }
  } catch (error) {
    if (error instanceof Response) return error;
    const message = error instanceof Error ? error.message : String(error);
    console.error(`[RiderX route update ${VERSION}]`, message);
    return json({ error: `${message} [backend ${VERSION}]` }, 500, corsHeaders);
  }
});
