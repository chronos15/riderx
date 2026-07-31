import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, json } from '../_shared/client.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));

    const { data, error } = await supabase.rpc('update_driver_location_rpc', {
      p_lat: body.lat,
      p_lng: body.lng,
      p_bearing: body.bearing ?? null,
      p_speed_mps: body.speed_mps ?? null,
      p_accuracy_m: body.accuracy_m ?? null,
      p_recorded_at: body.recorded_at ?? null,
    });

    if (error) return json({ error: error.message }, 400, corsHeaders);
    return json({ ok: true, user_id: user.id, data }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});
