import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { corsHeaders } from "../_shared/cors.ts";
import { assertUser, json } from "../_shared/client.ts";
import { offerRecipients, sendPushToUsers } from "../_shared/push.ts";

type RouteEstimate = {
  distanceKm: number;
  durationMin: number;
  profile: string;
};

function requiredCoordinate(value: unknown, label: string, min: number, max: number) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed < min || parsed > max) {
    throw new Error(`${label} inválida.`);
  }
  return parsed;
}

async function authoritativeRouteEstimate(body: Record<string, unknown>): Promise<RouteEstimate> {
  const pickupLat = requiredCoordinate(body.pickup_lat, 'Latitude de origem', -90, 90);
  const pickupLng = requiredCoordinate(body.pickup_lng, 'Longitude de origem', -180, 180);
  const destinationLat = requiredCoordinate(body.destination_lat, 'Latitude de destino', -90, 90);
  const destinationLng = requiredCoordinate(body.destination_lng, 'Longitude de destino', -180, 180);
  const token = (
    Deno.env.get('MAPBOX_ACCESS_TOKEN') ??
    Deno.env.get('MAPBOX_PUBLIC_TOKEN') ??
    ''
  ).trim();
  if (!token) {
    throw new Error('MAPBOX_ACCESS_TOKEN não configurado no Supabase.');
  }

  const profile = 'driving-traffic';
  const coordinates = `${pickupLng},${pickupLat};${destinationLng},${destinationLat}`;
  const url = new URL(`https://api.mapbox.com/directions/v5/mapbox/${profile}/${coordinates}`);
  url.searchParams.set('access_token', token);
  url.searchParams.set('alternatives', 'false');
  url.searchParams.set('geometries', 'geojson');
  url.searchParams.set('overview', 'false');
  url.searchParams.set('steps', 'false');
  url.searchParams.set('language', 'pt-BR');

  const response = await fetch(url, {
    headers: { Accept: 'application/json' },
    signal: AbortSignal.timeout(13000),
  });
  const payload = await response.json().catch(() => ({})) as {
    code?: string;
    message?: string;
    routes?: Array<{ distance?: number; duration?: number }>;
  };
  const route = payload.routes?.[0];
  const distanceMeters = Number(route?.distance);
  const durationSeconds = Number(route?.duration);
  if (!response.ok || payload.code !== 'Ok' || !Number.isFinite(distanceMeters) || !Number.isFinite(durationSeconds)) {
    throw new Error(payload.message || `Não foi possível calcular a rota (${response.status}).`);
  }

  return {
    distanceKm: Math.max(0.1, Math.round(distanceMeters) / 1000),
    durationMin: Math.max(1, Math.ceil(durationSeconds / 60)),
    profile,
  };
}

serve(async (req) => {
  if (req.method === "OPTIONS")
    return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST")
    return json({ error: "Método não permitido." }, 405, corsHeaders);

  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const paymentTiming = String(body.payment_timing ?? "postpaid")
      .trim()
      .toLowerCase();
    const paymentChannel = String(body.payment_channel ?? "physical")
      .trim()
      .toLowerCase();
    const paymentMethod = String(body.payment_method ?? "cash")
      .trim()
      .toLowerCase();
    const scheduledRaw = String(body.scheduled_for ?? '').trim();
    const scheduledFor = scheduledRaw ? new Date(scheduledRaw) : null;
    if (scheduledFor && (!Number.isFinite(scheduledFor.getTime()) ||
        scheduledFor.getTime() < Date.now() + 20 * 60 * 1000)) {
      return json({ error: 'Escolha um horário com pelo menos 20 minutos de antecedência.' }, 400, corsHeaders);
    }
    const passengerName = String(body.passenger_name ?? '').trim();
    const passengerPhone = String(body.passenger_phone ?? '').trim();
    const onlinePrepaid = paymentChannel === "online" &&
      paymentTiming === "prepaid" && ["pix", "card"].includes(paymentMethod);
    const physicalPostpaid = paymentChannel === "physical" &&
      paymentTiming === "postpaid" && ["pix", "card", "cash"].includes(paymentMethod);
    if (!onlinePrepaid && !physicalPostpaid) {
      return json(
        {
          error: "Online é somente pré-pago por Pix/cartão. Pós-pagamento é somente físico por Pix, cartão ou dinheiro.",
        },
        400,
        corsHeaders,
      );
    }

    // A distância e o tempo usados na tarifa são obtidos no servidor. Valores
    // enviados pelo app são apenas visuais e nunca são aceitos para cobrança.
    const routeEstimate = await authoritativeRouteEstimate(body);

    const rpcName = scheduledFor
      ? 'create_scheduled_ride_rpc'
      : 'request_ride_with_passenger_rpc';
    const rpcParams: Record<string, unknown> = {
      p_pickup_address: body.pickup_address,
      p_pickup_lat: body.pickup_lat,
      p_pickup_lng: body.pickup_lng,
      p_destination_address: body.destination_address,
      p_destination_lat: body.destination_lat,
      p_destination_lng: body.destination_lng,
      p_payment_method: paymentMethod,
      p_payment_timing: paymentTiming,
      p_payment_channel: paymentChannel,
      p_city: body.city ?? null,
      p_vehicle_category: body.vehicle_category ?? "x_compact",
      p_estimated_distance_km: routeEstimate.distanceKm,
      p_estimated_duration_min: routeEstimate.durationMin,
      p_passenger_name: passengerName || null,
      p_passenger_phone: passengerName ? passengerPhone || null : null,
      ...(scheduledFor ? { p_scheduled_for: scheduledFor.toISOString() } : {}),
    };
    const { data, error } = await supabase.rpc(rpcName, rpcParams);

    if (error) return json({ error: error.message }, 400, corsHeaders);

    const requestId = String(data?.ride_request?.id ?? "");
    const pushes = [];
    if (requestId && data?.ride_request?.status === "searching") {
      const offers = await offerRecipients(requestId);
      const estimatedPrice = Number(data?.ride_request?.estimated_price ?? 0);
      const passengerLabel = String(data?.ride_request?.passenger_name ?? '').trim();
      const offerTitle = estimatedPrice > 0
        ? `Nova corrida • R$ ${estimatedPrice.toFixed(2).replace('.', ',')}`
        : "Nova corrida próxima";
      pushes.push(
        ...(await Promise.all(
          offers.map((offer) =>
            sendPushToUsers(
              [{ userId: offer.driverUserId, appType: "driver" }],
              {
                eventType: "ride_offer_created",
                kind: "ride_offer",
                title: offerTitle,
                body: `${passengerLabel ? `Passageiro: ${passengerLabel} · ` : ''}${data?.ride_request?.pickup_address ?? "Embarque próximo"} · toque para conferir`,
                data: {
                  ride_request_id: requestId,
                  ride_offer_id: offer.offerId,
                  screen: "ride_offer",
                  pickup_address: data?.ride_request?.pickup_address ?? "",
                  pickup_lat: data?.ride_request?.pickup_lat ?? null,
                  pickup_lng: data?.ride_request?.pickup_lng ?? null,
                  destination_address: data?.ride_request?.destination_address ?? "",
                  destination_lat: data?.ride_request?.destination_lat ?? null,
                  destination_lng: data?.ride_request?.destination_lng ?? null,
                  estimated_price: data?.ride_request?.estimated_price ?? 0,
                  estimated_distance_km: data?.ride_request?.estimated_distance_km ?? 0,
                  estimated_duration_min: data?.ride_request?.estimated_duration_min ?? 0,
                  distance_to_pickup_km: offer.distanceToPickupKm,
                  visible_duration_seconds: offer.visibleDurationSeconds,
                  visible_until: offer.visibleUntil,
                  passenger_name: data?.ride_request?.passenger_name ?? "",
                  passenger_phone: data?.ride_request?.passenger_phone ?? "",
                },
                idempotencyKey: `ride_offer:${offer.offerId}`,
                channelId: "ride_calls",
              },
            ),
          ),
        )),
      );
    }
    return json(
      {
        ok: true,
        user_id: user.id,
        data,
        pricing_route: {
          source: 'mapbox_server',
          profile: routeEstimate.profile,
          distance_km: routeEstimate.distanceKm,
          duration_min: routeEstimate.durationMin,
        },
        push: pushes,
      },
      200,
      corsHeaders,
    );
  } catch (error) {
    if (error instanceof Response) return error;
    return json(
      { error: error instanceof Error ? error.message : "Erro inesperado." },
      500,
      corsHeaders,
    );
  }
});
