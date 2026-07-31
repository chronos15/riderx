import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, json } from '../_shared/client.ts';
import { sendPushToUsers } from '../_shared/push.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const offerId = String(body.ride_offer_id ?? '').trim();
    const requestIdFromBody = String(body.ride_request_id ?? '').trim();

    const rpc = offerId
      ? supabase.rpc('accept_driver_offer_rpc', { p_ride_offer_id: offerId })
      : supabase.rpc('accept_ride_rpc', { p_ride_request_id: requestIdFromBody });
    const { data, error } = await rpc;

    if (error) return json({ error: error.message }, 400, corsHeaders);

    const queued = data?.queued === true || data?.ride?.status === 'queued';
    const requestId = String(data?.ride_request?.id ?? requestIdFromBody);
    const rideId = String(data?.ride?.id ?? '');
    const clientId = String(data?.ride_request?.client_id ?? data?.ride?.client_id ?? '');
    const status = queued ? 'queued' : 'driver_arriving';
    const push = clientId
      ? await sendPushToUsers(
          [{ userId: clientId, appType: 'client' }],
          {
            eventType: queued ? 'ride_queued' : 'ride_accepted',
            kind: 'ride_update',
            title: queued ? 'Motorista reservado' : 'Motorista encontrado',
            body: queued
              ? 'O motorista concluirá a viagem atual e seguirá para o seu embarque.'
              : 'Seu motorista aceitou e já está a caminho.',
            data: {
              ride_request_id: requestId,
              ride_id: rideId,
              screen: 'active_ride',
              status,
              queued,
            },
            idempotencyKey: `ride:${rideId || requestId}:${status}`,
          },
        )
      : { sent: 0, failed: 0, skipped: 0 };

    return json({ ok: true, user_id: user.id, data, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json(
      { error: error instanceof Error ? error.message : 'Erro inesperado.' },
      500,
      corsHeaders,
    );
  }
});
