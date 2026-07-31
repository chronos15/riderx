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

    const { data, error } = await supabase.rpc('start_ride_rpc', {
      p_ride_id: body.ride_id,
      p_boarding_code: body.boarding_code ?? null,
    });

    if (error) return json({ error: error.message }, 400, corsHeaders);
    const rideId = String(data?.ride?.id ?? body.ride_id ?? '');
    const recipients = await rideRecipients(rideId, null);
    const push = recipients.clientId ? await sendPushToUsers(
      [{ userId: recipients.clientId, appType: 'client' }],
      {
        eventType: 'ride_started', kind: 'ride_update', title: 'Corrida iniciada',
        body: 'Boa viagem! Você pode acompanhar o trajeto pelo aplicativo.',
        data: { ride_id: rideId, screen: 'active_ride', status: 'in_progress' },
        idempotencyKey: `ride:${rideId}:started`,
      },
    ) : { sent: 0, failed: 0, skipped: 0 };
    return json({ ok: true, user_id: user.id, data, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});
