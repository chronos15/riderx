import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';

const backendVersion = 'mapbox-1.1.0-addresses-br';
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

type Point = { lat: number; lng: number };
type SearchBoxSuggestion = {
  name?: string;
  name_preferred?: string;
  mapbox_id?: string;
  feature_type?: string;
  address?: string;
  full_address?: string;
  place_formatted?: string;
  distance?: number;
  language?: string;
  maki?: string;
  poi_category?: string[];
  context?: Record<string, unknown>;
};
type SearchBoxFeature = {
  type?: string;
  geometry?: { type?: string; coordinates?: number[] };
  properties?: Record<string, unknown>;
};
type GeocodingFeature = {
  id?: string;
  type?: string;
  geometry?: { type?: string; coordinates?: number[] };
  properties?: Record<string, unknown>;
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

function token() {
  const value = (Deno.env.get('MAPBOX_ACCESS_TOKEN') ?? Deno.env.get('MAPBOX_PUBLIC_TOKEN') ?? '').trim();
  if (!value) throw new Error('MAPBOX_ACCESS_TOKEN não configurado no Supabase.');
  return value;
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

async function fetchJson(url: URL, label: string) {
  const response = await fetch(url.toString(), {
    signal: AbortSignal.timeout(9000),
    headers: { Accept: 'application/json' },
  });
  const raw = await response.text();
  let data: unknown;
  try {
    data = raw ? JSON.parse(raw) : {};
  } catch (_) {
    throw new Error(`${label} retornou resposta inválida (${response.status}).`);
  }
  if (!response.ok) {
    const item = data as Record<string, unknown>;
    throw new Error(firstText(item.message, item.error, `${label} retornou HTTP ${response.status}.`));
  }
  return data;
}

function normalizeSessionToken(value: unknown) {
  const raw = text(value);
  if (raw && /^[a-zA-Z0-9_-]{8,128}$/.test(raw)) return raw;
  return crypto.randomUUID();
}

function suggestionPayload(item: SearchBoxSuggestion) {
  const title = firstText(item.name_preferred, item.name, item.address, item.full_address, 'Local');
  const address = firstText(item.full_address, item.place_formatted, item.address, title);
  const subtitle = firstText(item.place_formatted, item.address, address === title ? '' : address);
  const distanceMeters = Number(item.distance);
  return {
    id: text(item.mapbox_id),
    place_id: text(item.mapbox_id),
    title,
    subtitle,
    address,
    distance_km: Number.isFinite(distanceMeters) ? Number((distanceMeters / 1000).toFixed(2)) : null,
    provider: 'mapbox',
    feature_type: text(item.feature_type),
    maki: text(item.maki),
    categories: item.poi_category ?? [],
  };
}

function locationPayload(feature: SearchBoxFeature, placeId: string) {
  const properties = feature.properties ?? {};
  const point = asCoordinate(feature.geometry?.coordinates) ?? asCoordinate(properties.coordinates);
  if (!point) throw new Error('Mapbox Search não retornou coordenadas válidas.');
  const title = firstText(properties.name_preferred, properties.name, properties.address);
  const address = firstText(properties.full_address, properties.place_formatted, properties.address, title);
  return {
    id: firstText(properties.mapbox_id, placeId),
    place_id: firstText(properties.mapbox_id, placeId),
    title,
    address,
    lat: point.lat,
    lng: point.lng,
    provider: 'mapbox',
  };
}

function geocodingSuggestionPayload(feature: GeocodingFeature) {
  const properties = feature.properties ?? {};
  const point =
    asCoordinate(feature.geometry?.coordinates) ??
    asCoordinate(properties.coordinates);
  if (!point) return null;

  const rawId = firstText(properties.mapbox_id, feature.id, crypto.randomUUID());
  const title = firstText(
    properties.name_preferred,
    properties.name,
    properties.full_address,
    'Endereço',
  );
  const address = firstText(
    properties.full_address,
    title && properties.place_formatted ? `${title}, ${text(properties.place_formatted)}` : '',
    properties.place_formatted,
    title,
  );
  const subtitle = firstText(
    properties.place_formatted,
    address === title ? '' : address,
  );

  return {
    id: `geocoding:${rawId}`,
    place_id: `geocoding:${rawId}`,
    title,
    subtitle,
    address,
    lat: point.lat,
    lng: point.lng,
    provider: 'mapbox_geocoding',
    feature_type: firstText(properties.feature_type, 'address'),
    distance_km: null,
  };
}

function dedupeSuggestions(items: Array<Record<string, unknown>>) {
  const seen = new Set<string>();
  const output: Array<Record<string, unknown>> = [];
  for (const item of items) {
    const address = text(item.address || item.title)
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, ' ')
      .trim();
    const lat = Number(item.lat);
    const lng = Number(item.lng);
    const coordinateKey = Number.isFinite(lat) && Number.isFinite(lng)
      ? `${lat.toFixed(5)},${lng.toFixed(5)}`
      : '';
    const key = `${address}|${coordinateKey}`;
    if (!address || seen.has(key)) continue;
    seen.add(key);
    output.push(item);
  }
  return output;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ ok: false, error: 'Método não permitido.' }, 405);

  try {
    requireAuthHeader(req);
    const body = await req.json().catch(() => ({})) as Record<string, unknown>;
    const action = text(body.action || 'autocomplete').toLowerCase();
    const sessionToken = normalizeSessionToken(body.session_token);
    const country = text(body.country || 'br').toLowerCase();

    if (action === 'resolve' || action === 'retrieve') {
      const placeId = text(body.place_id ?? body.mapbox_id);
      if (!placeId) return json({ ok: false, error: 'place_id obrigatório.' }, 400);
      const url = new URL(`https://api.mapbox.com/search/searchbox/v1/retrieve/${encodeURIComponent(placeId)}`);
      url.searchParams.set('access_token', token());
      url.searchParams.set('session_token', sessionToken);
      const data = await fetchJson(url, 'Mapbox Search Retrieve') as { features?: SearchBoxFeature[] };
      const feature = data.features?.[0];
      if (!feature) throw new Error('Local não encontrado no Mapbox Search.');
      return json({
        ok: true,
        provider: 'mapbox',
        session_token: sessionToken,
        location: locationPayload(feature, placeId),
        backend_version: backendVersion,
      });
    }

    const query = text(body.query);
    if (query.length < 2) {
      return json({ ok: true, provider: 'mapbox', session_token: sessionToken, suggestions: [] });
    }

    const proximity = asPoint(body.proximity);
    const accessToken = token();

    // Search Box é mantido para POIs e nomes conhecidos. Para endereços
    // brasileiros com rua + número, o Geocoding v6 é consultado em paralelo,
    // pois possui cobertura global de address/street e retorna coordenadas já
    // na sugestão. Isso restaura o comportamento de endereço completo.
    const searchBoxUrl = new URL('https://api.mapbox.com/search/searchbox/v1/suggest');
    searchBoxUrl.searchParams.set('q', query);
    searchBoxUrl.searchParams.set('access_token', accessToken);
    searchBoxUrl.searchParams.set('session_token', sessionToken);
    searchBoxUrl.searchParams.set('language', 'pt');
    searchBoxUrl.searchParams.set('country', country || 'br');
    searchBoxUrl.searchParams.set('limit', '8');
    searchBoxUrl.searchParams.set('navigation_profile', 'driving');
    if (proximity) {
      searchBoxUrl.searchParams.set('proximity', `${proximity.lng},${proximity.lat}`);
    }

    const geocodingUrl = new URL('https://api.mapbox.com/search/geocode/v6/forward');
    geocodingUrl.searchParams.set('q', query);
    geocodingUrl.searchParams.set('access_token', accessToken);
    geocodingUrl.searchParams.set('language', 'pt');
    geocodingUrl.searchParams.set('country', country || 'br');
    geocodingUrl.searchParams.set('autocomplete', 'true');
    geocodingUrl.searchParams.set('types', 'address,street,place,locality,neighborhood');
    geocodingUrl.searchParams.set('limit', '8');
    if (proximity) {
      geocodingUrl.searchParams.set('proximity', `${proximity.lng},${proximity.lat}`);
    }

    const [searchBoxResult, geocodingResult] = await Promise.allSettled([
      fetchJson(searchBoxUrl, 'Mapbox Search Suggest'),
      fetchJson(geocodingUrl, 'Mapbox Geocoding v6'),
    ]);

    const searchBoxSuggestions = searchBoxResult.status === 'fulfilled'
      ? ((searchBoxResult.value as { suggestions?: SearchBoxSuggestion[] }).suggestions ?? [])
          .map(suggestionPayload)
          .filter((item) => item.id && (item.title || item.address))
      : [];

    const geocodingSuggestions = geocodingResult.status === 'fulfilled'
      ? ((geocodingResult.value as { features?: GeocodingFeature[] }).features ?? [])
          .map(geocodingSuggestionPayload)
          .filter((item): item is NonNullable<typeof item> => item != null)
      : [];

    if (searchBoxResult.status === 'rejected' && geocodingResult.status === 'rejected') {
      throw new Error('Os serviços de busca do Mapbox não responderam.');
    }

    const hasHouseNumber = /\d/.test(query);
    const suggestions = dedupeSuggestions(
      hasHouseNumber
        ? [...geocodingSuggestions, ...searchBoxSuggestions]
        : [...searchBoxSuggestions, ...geocodingSuggestions],
    ).slice(0, 8);

    return json({
      ok: true,
      provider: 'mapbox',
      session_token: sessionToken,
      suggestions,
      backend_version: backendVersion,
    });
  } catch (error) {
    if (error instanceof Response) return error;
    const message = error instanceof Error ? error.message : 'Erro inesperado ao consultar o Mapbox.';
    console.error(`[RiderX Places ${backendVersion}]`, message);
    return json({ ok: false, provider: 'mapbox', error: message }, 502);
  }
});
