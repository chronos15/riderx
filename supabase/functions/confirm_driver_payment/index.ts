import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { notifyPromotedQueuedRide } from '../_shared/queued_ride.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  }

  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const operationStartedAt = new Date(Date.now() - 5_000).toISOString();
    const rideId = String(body.ride_id ?? '').trim();
    if (!rideId) {
      return json({ error: 'Informe a corrida.' }, 400, corsHeaders);
    }

    const { data, error } = await supabase.rpc('confirm_driver_payment_rpc', {
      p_ride_id: rideId,
      p_receipt_reference: body.receipt_reference ?? null,
      p_confirmation_note: body.confirmation_note ?? null,
    });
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
    const destinations = [
      recipients.clientId
        ? { userId: recipients.clientId, appType: 'client' as const }
        : null,
      recipients.driverUserId && recipients.driverUserId !== user.id
        ? { userId: recipients.driverUserId, appType: 'driver' as const }
        : null,
    ].filter(Boolean) as Array<{
      userId: string;
      appType: 'client' | 'driver';
    }>;

    const method = String(data?.ride?.payment_method ?? 'cash');
    const timing = String(data?.ride?.payment_timing ?? 'postpaid');
    const push = await sendPushToUsers(destinations, {
      eventType: 'payment_paid',
      kind: 'ride_update',
      title: 'Pagamento confirmado',
      body: timing === 'prepaid'
        ? 'O motorista confirmou o recebimento. A corrida já pode começar.'
        : 'O motorista confirmou o recebimento da corrida.',
      data: {
        ride_id: rideId,
        payment_status: 'paid',
        payment_method: method,
        payment_channel: 'physical',
        screen: 'payment_receipt',
      },
      idempotencyKey: `payment:${rideId}:driver-physical:paid`,
    });

    return json({ ok: true, data, queuePromotion, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({
      error: error instanceof Error
        ? error.message
        : 'Erro ao confirmar o pagamento físico.',
    }, 500, corsHeaders);
  }
});
