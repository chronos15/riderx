import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';

const backendVersion = 'mapbox-1.3.0';
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

type Point = { lat: number; lng: number };
type GeocodeResult = Point & { address: string; name?: string; mapboxId?: string };
type MapboxFeature = {
  id?: string;
  type?: string;
  geometry?: { type?: string; coordinates?: number[] | number[][] };
  properties?: Record<string, unknown>;
};
type MapboxDirectionsResponse = {
  code?: string;
  message?: string;
  routes?: Array<{
    distance?: number;
    duration?: number;
    geometry?: { type?: string; coordinates?: Array<[number, number]> };
    legs?: Array<{
      annotation?: {
        maxspeed?: Array<
          | { speed?: number; unit?: string }
          | 'unknown'
          | 'none'
          | null
        >;
      };
      steps?: Array<{
        distance?: number;
        duration?: number;
        name?: string;
        ref?: string;
        destinations?: string;
        driving_side?: string;
        geometry?: { type?: string; coordinates?: Array<[number, number]> };
        maneuver?: {
          type?: string;
          modifier?: string;
          instruction?: string;
          bearing_before?: number;
          bearing_after?: number;
          location?: [number, number];
          exit?: number;
        };
        bannerInstructions?: unknown[];
        voiceInstructions?: unknown[];
      }>;
    }>;
  }>;
  waypoints?: Array<{
    name?: string;
    location?: [number, number];
    distance?: number;
  }>;
};

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function requireAuthHeader(req: Request) {
  const auth = req.headers.get('authorization') ?? '';
  const apikey = req.headers.get('apikey') ?? '';
  if (!auth.toLowerCase().startsWith('bearer ') && apikey.trim().length === 0) {
    throw json({ ok: false, error: 'Usuário não autenticado.' }, 401);
  }
}

function mapboxToken() {
  const token = (
    Deno.env.get('MAPBOX_ACCESS_TOKEN') ??
    Deno.env.get('MAPBOX_PUBLIC_TOKEN') ??
    ''
  ).trim();
  if (!token) throw new Error('MAPBOX_ACCESS_TOKEN não configurado no Supabase.');
  return token;
}

function asPoint(value: unknown): Point | null {
  if (!value || typeof value !== 'object') return null;
  const item = value as Record<string, unknown>;
  const lat = Number(item.lat);
  const lng = Number(item.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  if (Math.abs(lat) > 90 || Math.abs(lng) > 180) return null;
  return { lat, lng };
}

function asCoordinate(value: unknown): Point | null {
  if (!Array.isArray(value) || value.length < 2) return null;
  const lng = Number(value[0]);
  const lat = Number(value[1]);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  return { lat, lng };
}

function pointPayload(point: Point, address?: string, label?: string) {
  return {
    lat: point.lat,
    lng: point.lng,
    address: address ?? `${point.lat}, ${point.lng}`,
    ...(label ? { label } : {}),
  };
}

function text(value: unknown) {
  return String(value ?? '').trim();
}

function firstText(...values: unknown[]) {
  for (const value of values) {
    const result = text(value);
    if (result) return result;
  }
  return '';
}

function featurePoint(feature: MapboxFeature | undefined): Point | null {
  if (!feature) return null;
  const geometry = feature.geometry;
  if (geometry?.type === 'Point') return asCoordinate(geometry.coordinates);
  const props = feature.properties ?? {};
  return asCoordinate(props.coordinates) ?? asCoordinate(props.routable_points);
}

function featureAddress(feature: MapboxFeature | undefined, fallback: string) {
  const properties = feature?.properties ?? {};
  return firstText(
    properties.full_address,
    properties.place_formatted,
    properties.address,
    properties.name_preferred,
    properties.name,
    fallback,
  );
}

async function fetchJson(url: URL, sourceLabel: string, timeoutMs = 10000) {
  const response = await fetch(url.toString(), {
    signal: AbortSignal.timeout(timeoutMs),
    headers: { Accept: 'application/json' },
  });
  const raw = await response.text();
  let data: unknown;
  try {
    data = raw ? JSON.parse(raw) : {};
  } catch (_) {
    throw new Error(`${sourceLabel} retornou resposta inválida (${response.status}).`);
  }
  if (!response.ok) {
    const item = data as Record<string, unknown>;
    throw new Error(firstText(item.message, item.error, `${sourceLabel} retornou HTTP ${response.status}.`));
  }
  return data;
}

async function geocodeAddress(address: string, proximity?: Point | null): Promise<GeocodeResult> {
  const url = new URL('https://api.mapbox.com/search/geocode/v6/forward');
  url.searchParams.set('q', address);
  url.searchParams.set('access_token', mapboxToken());
  url.searchParams.set('country', 'br');
  url.searchParams.set('language', 'pt');
  url.searchParams.set('limit', '1');
  url.searchParams.set('autocomplete', 'false');
  if (proximity) url.searchParams.set('proximity', `${proximity.lng},${proximity.lat}`);

  const data = await fetchJson(url, 'Mapbox Geocoding') as { features?: MapboxFeature[] };
  const feature = data.features?.[0];
  const point = featurePoint(feature);
  if (!point) throw new Error(`Mapbox não encontrou coordenadas para: ${address}`);
  return {
    ...point,
    address: featureAddress(feature, address),
    name: firstText(feature?.properties?.name, feature?.properties?.name_preferred),
    mapboxId: text(feature?.properties?.mapbox_id ?? feature?.id),
  };
}

async function reverseGeocode(point: Point): Promise<GeocodeResult> {
  const url = new URL('https://api.mapbox.com/search/geocode/v6/reverse');
  url.searchParams.set('longitude', String(point.lng));
  url.searchParams.set('latitude', String(point.lat));
  url.searchParams.set('access_token', mapboxToken());
  url.searchParams.set('country', 'br');
  url.searchParams.set('language', 'pt');
  url.searchParams.set('limit', '1');

  const data = await fetchJson(url, 'Mapbox Reverse Geocoding') as { features?: MapboxFeature[] };
  const feature = data.features?.[0];
  return {
    ...point,
    address: featureAddress(feature, `${point.lat}, ${point.lng}`),
    name: firstText(feature?.properties?.name, feature?.properties?.name_preferred),
    mapboxId: text(feature?.properties?.mapbox_id ?? feature?.id),
  };
}

function directionsProfile(value: unknown) {
  const requested = text(value || Deno.env.get('MAPBOX_DIRECTIONS_PROFILE')).toLowerCase();
  const allowed = new Set(['driving-traffic', 'driving', 'walking', 'cycling']);
  return allowed.has(requested) ? requested : 'driving-traffic';
}

async function directions(
  origin: Point,
  destination: Point,
  body: Record<string, unknown>,
): Promise<MapboxDirectionsResponse> {
  const profile = directionsProfile(body.profile);
  const coordinates = `${origin.lng},${origin.lat};${destination.lng},${destination.lat}`;
  const url = new URL(`https://api.mapbox.com/directions/v5/mapbox/${profile}/${coordinates}`);
  url.searchParams.set('access_token', mapboxToken());
  url.searchParams.set('alternatives', body.alternatives === true ? 'true' : 'false');
  url.searchParams.set(
    'annotations',
    profile.startsWith('driving')
      ? 'distance,duration,maxspeed'
      : 'distance,duration',
  );
  url.searchParams.set('banner_instructions', 'true');
  url.searchParams.set('voice_instructions', 'true');
  url.searchParams.set('voice_units', 'metric');
  url.searchParams.set('continue_straight', body.continue_straight === false ? 'false' : 'true');
  url.searchParams.set('geometries', 'geojson');
  url.searchParams.set('language', 'pt-BR');
  url.searchParams.set('overview', 'full');
  url.searchParams.set('steps', 'true');

  const bearing = Number(body.origin_bearing);
  if (Number.isFinite(bearing)) {
    const normalized = Math.round(((bearing % 360) + 360) % 360);
    url.searchParams.set('bearings', `${normalized},70;`);
  }
  const accuracy = Number(body.origin_accuracy_m);
  if (Number.isFinite(accuracy) || Number.isFinite(bearing)) {
    const radius = Math.round(Math.max(10, Math.min(100, (Number.isFinite(accuracy) ? accuracy : 25) * 2)));
    url.searchParams.set('radiuses', `${radius};unlimited`);
  }

  return await fetchJson(url, 'Mapbox Directions', 13000) as MapboxDirectionsResponse;
}

function coordinatesToPoints(coords?: Array<[number, number]>): Point[] {
  if (!Array.isArray(coords)) return [];
  const result: Point[] = [];
  for (const coordinate of coords) {
    const point = asCoordinate(coordinate);
    if (point) result.push(point);
  }
  return result;
}

function navigationSteps(route: NonNullable<MapboxDirectionsResponse['routes']>[number]) {
  const result: Record<string, unknown>[] = [];
  for (const leg of route.legs ?? []) {
    for (const step of leg.steps ?? []) {
      const maneuver = step.maneuver ?? {};
      const location = asCoordinate(maneuver.location);
      if (!location) continue;
      result.push({
        name: text(step.name),
        ref: text(step.ref),
        destinations: text(step.destinations),
        instruction: text(maneuver.instruction),
        maneuver_type: text(maneuver.type) || 'continue',
        maneuver_modifier: text(maneuver.modifier) || 'straight',
        distance_m: Number(step.distance ?? 0),
        duration_s: Number(step.duration ?? 0),
        bearing_before: Number(maneuver.bearing_before ?? 0),
        bearing_after: Number(maneuver.bearing_after ?? 0),
        driving_side: text(step.driving_side),
        exit: maneuver.exit ?? null,
        location,
        geometry: step.geometry ?? null,
        banner_instructions: step.bannerInstructions ?? [],
        voice_instructions: step.voiceInstructions ?? [],
      });
    }
  }
  return result;
}

function segmentSpeedLimitsKph(
  route: NonNullable<MapboxDirectionsResponse['routes']>[number],
) {
  const result: Array<number | null> = [];
  for (const leg of route.legs ?? []) {
    for (const item of leg.annotation?.maxspeed ?? []) {
      if (!item || typeof item === 'string') {
        result.push(null);
        continue;
      }
      const speed = Number(item.speed);
      if (!Number.isFinite(speed) || speed <= 0) {
        result.push(null);
        continue;
      }
      const unit = text(item.unit).toLowerCase();
      result.push(
        Number((unit === 'mph' ? speed * 1.609344 : speed).toFixed(1)),
      );
    }
  }
  return result;
}

function haversineMeters(a: Point, b: Point) {
  const radius = 6371000;
  const toRad = (value: number) => value * Math.PI / 180;
  const dLat = toRad(b.lat - a.lat);
  const dLng = toRad(b.lng - a.lng);
  const lat1 = toRad(a.lat);
  const lat2 = toRad(b.lat);
  const h = Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLng / 2) ** 2;
  return radius * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
}

function offsetPoint(origin: Point, distanceM: number, bearingDeg: number): Point {
  const radius = 6371000;
  const angular = distanceM / radius;
  const bearing = bearingDeg * Math.PI / 180;
  const lat1 = origin.lat * Math.PI / 180;
  const lng1 = origin.lng * Math.PI / 180;
  const lat2 = Math.asin(
    Math.sin(lat1) * Math.cos(angular) +
    Math.cos(lat1) * Math.sin(angular) * Math.cos(bearing),
  );
  const lng2 = lng1 + Math.atan2(
    Math.sin(bearing) * Math.sin(angular) * Math.cos(lat1),
    Math.cos(angular) - Math.sin(lat1) * Math.sin(lat2),
  );
  return { lat: lat2 * 180 / Math.PI, lng: lng2 * 180 / Math.PI };
}

async function snapPickupSeed(seed: Point, destination: Point) {
  const coordinates = `${seed.lng},${seed.lat};${destination.lng},${destination.lat}`;
  const url = new URL(`https://api.mapbox.com/directions/v5/mapbox/driving-traffic/${coordinates}`);
  url.searchParams.set('access_token', mapboxToken());
  url.searchParams.set('alternatives', 'false');
  url.searchParams.set('continue_straight', 'false');
  url.searchParams.set('geometries', 'geojson');
  url.searchParams.set('overview', 'full');
  url.searchParams.set('steps', 'false');
  url.searchParams.set('language', 'pt-BR');
  url.searchParams.set('radiuses', '55;unlimited');
  url.searchParams.set('approaches', 'curb;unrestricted');
  const response = await fetchJson(url, 'Mapbox Pickup Snap', 9000) as MapboxDirectionsResponse;
  if (response.code !== 'Ok') return null;
  const point = asCoordinate(response.waypoints?.[0]?.location);
  const route = response.routes?.[0];
  if (!point || !route) return null;
  return {
    point,
    distanceKm: Math.max(0.1, Number(route.distance ?? 0) / 1000),
    durationMin: Math.max(1, Math.ceil(Number(route.duration ?? 0) / 60)),
    waypointName: text(response.waypoints?.[0]?.name),
    geometry: coordinatesToPoints(route.geometry?.coordinates),
  };
}

function pointAlongLine(points: Point[], distanceM: number): Point | null {
  if (points.length < 2) return null;
  let travelled = 0;
  for (let index = 1; index < points.length; index++) {
    const start = points[index - 1];
    const end = points[index];
    const segment = haversineMeters(start, end);
    if (segment <= 0) continue;
    if (travelled + segment >= distanceM) {
      const t = Math.max(0, Math.min(1, (distanceM - travelled) / segment));
      return {
        lat: start.lat + (end.lat - start.lat) * t,
        lng: start.lng + (end.lng - start.lng) * t,
      };
    }
    travelled += segment;
  }
  return points[points.length - 1];
}

async function buildPickupCandidates(origin: Point, destination: Point) {
  const seeds = [
    origin,
    offsetPoint(origin, 24, 0),
    offsetPoint(origin, 28, 120),
    offsetPoint(origin, 28, 240),
    offsetPoint(origin, 48, 60),
    offsetPoint(origin, 48, 180),
    offsetPoint(origin, 48, 300),
  ];
  const snapped = await Promise.all(
    seeds.map((seed) => snapPickupSeed(seed, destination).catch(() => null)),
  );
  const unique: Array<NonNullable<Awaited<ReturnType<typeof snapPickupSeed>>>> = [];
  for (const item of snapped) {
    if (!item) continue;
    if (haversineMeters(origin, item.point) > 140) continue;
    if (unique.some((other) => haversineMeters(other.point, item.point) < 13)) continue;
    unique.push(item);
  }
  unique.sort((a, b) => {
    const routeDelta = a.durationMin - b.durationMin;
    if (routeDelta !== 0) return routeDelta;
    return haversineMeters(origin, a.point) - haversineMeters(origin, b.point);
  });
  let reference = unique.find((item) => item.geometry?.length >= 2);
  if (!reference) {
    const fallback = await directions(origin, destination, {
      profile: 'driving-traffic',
      continue_straight: false,
    }).catch(() => null);
    const fallbackRoute = fallback?.routes?.[0];
    const geometry = coordinatesToPoints(fallbackRoute?.geometry?.coordinates);
    if (fallbackRoute && geometry.length >= 2) {
      reference = {
        point: geometry[0],
        distanceKm: Math.max(.1, Number(fallbackRoute.distance ?? 0) / 1000),
        durationMin: Math.max(1, Math.ceil(Number(fallbackRoute.duration ?? 0) / 60)),
        waypointName: text(fallback?.waypoints?.[0]?.name),
        geometry,
      };
      if (!unique.some((item) => haversineMeters(item.point, reference!.point) < 13)) {
        unique.unshift(reference);
      }
    }
  }
  const selected = unique.slice(0, 3);
  for (const distance of [16, 34, 56, 82, 110, 135]) {
    if (selected.length >= 3 || !reference) break;
    const point = pointAlongLine(reference.geometry, distance);
    if (!point || haversineMeters(origin, point) > 140) continue;
    if (selected.some((other) => haversineMeters(other.point, point) < 13)) continue;
    const remainingRatio = Math.max(.2, 1 - distance / Math.max(100, reference.distanceKm * 1000));
    selected.push({
      point,
      distanceKm: Math.max(.1, reference.distanceKm * remainingRatio),
      durationMin: Math.max(1, Math.ceil(reference.durationMin * remainingRatio)),
      waypointName: '',
      geometry: reference.geometry,
    });
  }
  if (selected.length === 0) {
    selected.push({ point: origin, distanceKm: 0, durationMin: 1, waypointName: '', geometry: [] });
  }
  const resolved = await Promise.all(selected.map(async (item, index) => {
    const address = await reverseGeocode(item.point).catch(() => ({
      ...item.point,
      address: item.waypointName || `Ponto de embarque ${index + 1}`,
    }));
    return {
      id: `pickup-${index + 1}`,
      label: index === 0 ? 'Melhor ponto sugerido' : `Opção ${index + 1}`,
      address: address.address || item.waypointName || `Ponto de embarque ${index + 1}`,
      lat: item.point.lat,
      lng: item.point.lng,
      walking_distance_m: Math.round(haversineMeters(origin, item.point)),
      route_distance_km: Number(item.distanceKm.toFixed(3)),
      route_duration_min: item.durationMin,
    };
  }));
  return resolved;
}

function routePayload(
  route: NonNullable<MapboxDirectionsResponse['routes']>[number],
  index: number,
) {
  const distanceMeters = Number(route.distance ?? 0);
  const durationSeconds = Number(route.duration ?? 0);
  return {
    id: `route-${index}`,
    distance_km: Number((distanceMeters / 1000).toFixed(3)),
    duration_min: Math.max(1, Math.ceil(durationSeconds / 60)),
    distance_m: distanceMeters,
    duration_s: durationSeconds,
    points: coordinatesToPoints(route.geometry?.coordinates),
    geometry: route.geometry,
    navigation_steps: navigationSteps(route),
    segment_speed_limits_kph: segmentSpeedLimitsKph(route),
  };
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ ok: false, error: 'Método não permitido.' }, 405);

  try {
    requireAuthHeader(req);
    const body = await req.json().catch(() => ({})) as Record<string, unknown>;
    const action = text(body.action || 'route').toLowerCase();
    console.log(`[RiderX Route ${backendVersion}]`, { action });

    if (action === 'geocode') {
      const address = text(body.address);
      if (address.length < 3) return json({ ok: false, error: 'Endereço obrigatório.' }, 400);
      const result = await geocodeAddress(address, asPoint(body.proximity));
      return json({
        ok: true,
        provider: 'mapbox',
        ...result,
        location: pointPayload(result, result.address),
      });
    }

    if (action === 'reverse') {
      const point = asPoint(body.point ?? body.location ?? body);
      if (!point) return json({ ok: false, error: 'Coordenadas obrigatórias.' }, 400);
      const result = await reverseGeocode(point);
      return json({
        ok: true,
        provider: 'mapbox',
        ...result,
        location: pointPayload(result, result.address),
      });
    }

    if (action === 'pickup_candidates') {
      const origin = asPoint(body.origin ?? body.pickup);
      const destination = asPoint(body.destination);
      if (!origin || !destination) {
        return json({
          ok: false,
          error: 'Origem e destino são obrigatórios para sugerir o embarque.',
        }, 400);
      }
      const candidates = await buildPickupCandidates(origin, destination);
      return json({
        ok: true,
        provider: 'mapbox',
        candidates,
        backend_version: backendVersion,
      });
    }

    let origin = asPoint(body.origin);
    let destination = asPoint(body.destination);
    let originAddress = text(body.origin_address);
    let destinationAddress = text(body.destination_address);

    if (!origin && originAddress) {
      const result = await geocodeAddress(originAddress);
      origin = result;
      originAddress = result.address;
    }
    if (!destination && destinationAddress) {
      const result = await geocodeAddress(destinationAddress, origin);
      destination = result;
      destinationAddress = result.address;
    }
    if (!origin || !destination) {
      return json({ ok: false, error: 'Origem e destino válidos são obrigatórios.' }, 400);
    }

    const response = await directions(origin, destination, body);
    if (response.code !== 'Ok') {
      throw new Error(firstText(response.message, `Mapbox Directions retornou ${response.code ?? 'erro desconhecido'}.`));
    }
    const routes = response.routes ?? [];
    const route = routes[0];
    if (!route) throw new Error('Mapbox não encontrou uma rota viária para os pontos informados.');

    const routeOptions = routes
      .map((item, index) => routePayload(item, index))
      .filter((item) => item.points.length >= 2);
    const primary = routeOptions[0];
    if (!primary) throw new Error('Mapbox retornou uma rota sem geometria válida.');

    const snappedOrigin = asCoordinate(response.waypoints?.[0]?.location) ?? origin;
    const snappedDestination = asCoordinate(response.waypoints?.[1]?.location) ?? destination;

    return json({
      ok: true,
      provider: 'mapbox',
      profile: directionsProfile(body.profile),
      raw_status: 'OK',
      distance_km: primary.distance_km,
      duration_min: primary.duration_min,
      distance_m: primary.distance_m,
      duration_s: primary.duration_s,
      origin_point: pointPayload(snappedOrigin, originAddress || response.waypoints?.[0]?.name || undefined, 'Origem'),
      destination_point: pointPayload(snappedDestination, destinationAddress || response.waypoints?.[1]?.name || undefined, 'Destino'),
      points: primary.points,
      geometry: primary.geometry,
      navigation_steps: primary.navigation_steps,
      segment_speed_limits_kph: primary.segment_speed_limits_kph,
      route_options: routeOptions,
      waypoints: response.waypoints ?? [],
      backend_version: backendVersion,
    });
  } catch (error) {
    if (error instanceof Response) return error;
    const message = error instanceof Error ? error.message : 'Erro inesperado ao consultar o Mapbox.';
    console.error(`[RiderX Route ${backendVersion}]`, message);
    return json({ ok: false, provider: 'mapbox', raw_status: 'ERROR', error: message }, 502);
  }
});
