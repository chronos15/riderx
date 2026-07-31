import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { notifyPromotedQueuedRide } from '../_shared/queued_ride.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const rideId = String(body.ride_id ?? '');
    const operationStartedAt = new Date(Date.now() - 5_000).toISOString();
    const { data, error } = await supabase.rpc('confirm_cash_payment_rpc', { p_ride_id: rideId });
    if (error) return json({ error: error.message }, 400, corsHeaders);

    const admin = createAdminClient();
    const { data: paidRide } = await admin
      .from('rides')
      .select('driver_id')
      .eq('id', rideId)
      .maybeSingle();
    const queuePromotion = await notifyPromotedQueuedRide(
      admin,
      paidRide?.driver_id ?? null,
      rideId,
      operationStartedAt,
    ).catch((queueError) => ({
      promoted: false,
      error: queueError instanceof Error ? queueError.message : String(queueError),
    }));

    const recipients = await rideRecipients(rideId, null);
    const push = recipients.clientId
      ? await sendPushToUsers([{ userId: recipients.clientId, appType: 'client' }], {
          eventType: 'payment_paid',
          kind: 'ride_update',
          title: 'Pagamento confirmado',
          body: 'O motorista confirmou o recebimento em dinheiro.',
          data: { ride_id: rideId, payment_status: 'paid', screen: 'payment_receipt' },
          idempotencyKey: `payment:${rideId}:cash:paid`,
        })
      : null;
    return json({ data, queuePromotion, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro ao confirmar o dinheiro.' }, 500, corsHeaders);
  }
});
