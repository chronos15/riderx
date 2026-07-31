import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const { data, error } = await supabase.rpc('mark_driver_arrived_rpc', { p_ride_id: body.ride_id });
    if (error) return json({ error: error.message }, 400, corsHeaders);
    const rideId = String(data?.ride?.id ?? body.ride_id ?? '');
    const recipients = await rideRecipients(rideId, null);
    const push = recipients.clientId ? await sendPushToUsers(
      [{ userId: recipients.clientId, appType: 'client' }],
      {
        eventType: 'driver_arrived', kind: 'ride_update', title: 'Seu motorista chegou',
        body: 'O veículo está no local de embarque.',
        data: { ride_id: rideId, screen: 'active_ride', status: 'driver_arrived' },
        idempotencyKey: `ride:${rideId}:driver_arrived`,
      },
    ) : { sent: 0, failed: 0, skipped: 0 };
    return json({ ok: true, user_id: user.id, data, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});
