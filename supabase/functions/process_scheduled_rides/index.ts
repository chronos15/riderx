import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { createAdminClient, json } from '../_shared/client.ts';
import { offerRecipients, sendPushToUsers } from '../_shared/push.ts';

function authorize(req: Request) {
  const expected = (Deno.env.get('SCHEDULE_CRON_SECRET') ?? '').trim();
  const provided = (req.headers.get('x-riderx-cron-secret') ?? '').trim();
  const bearer = (req.headers.get('authorization') ?? '').replace(/^Bearer\s+/i, '').trim();
  const serviceRole = (Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '').trim();
  if (!expected || (provided !== expected && bearer !== serviceRole)) {
    throw new Response(JSON.stringify({ error: 'Processador não autorizado.' }), {
      status: 401,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
}

async function sendOfferPushes(request: Record<string, unknown>) {
  const requestId = String(request.id ?? '');
  const offers = await offerRecipients(requestId);
  const estimatedPrice = Number(request.estimated_price ?? 0);
  const passenger = String(request.passenger_name ?? '').trim();
  const title = estimatedPrice > 0
    ? `Nova corrida • R$ ${estimatedPrice.toFixed(2).replace('.', ',')}`
    : 'Nova corrida próxima';
  return Promise.all(offers.map((offer) => sendPushToUsers(
    [{ userId: offer.driverUserId, appType: 'driver' }],
    {
      eventType: 'ride_offer_created',
      kind: 'ride_offer',
      title,
      body: `${passenger ? `Passageiro: ${passenger} · ` : ''}${request.pickup_address ?? 'Embarque próximo'} · toque para conferir`,
      data: {
        ride_request_id: requestId,
        ride_offer_id: offer.offerId,
        screen: 'ride_offer',
        pickup_address: request.pickup_address ?? '',
        pickup_lat: request.pickup_lat ?? null,
        pickup_lng: request.pickup_lng ?? null,
        destination_address: request.destination_address ?? '',
        destination_lat: request.destination_lat ?? null,
        destination_lng: request.destination_lng ?? null,
        estimated_price: request.estimated_price ?? 0,
        estimated_distance_km: request.estimated_distance_km ?? 0,
        estimated_duration_min: request.estimated_duration_min ?? 0,
        distance_to_pickup_km: offer.distanceToPickupKm,
        visible_duration_seconds: offer.visibleDurationSeconds,
        visible_until: offer.visibleUntil,
        passenger_name: request.passenger_name ?? '',
        passenger_phone: request.passenger_phone ?? '',
        scheduled_ride: true,
      },
      idempotencyKey: `ride_offer:${offer.offerId}`,
      channelId: 'ride_calls',
    },
  )));
}

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    authorize(req);
    const admin = createAdminClient();
    const now = new Date();
    const reminderLimit = new Date(now.getTime() + 15 * 60 * 1000).toISOString();

    const reminders = await admin
      .from('ride_requests')
      .select('*')
      .eq('status', 'scheduled')
      .is('schedule_reminder_sent_at', null)
      .gt('scheduled_for', now.toISOString())
      .lte('scheduled_for', reminderLimit)
      .limit(200);
    if (reminders.error) throw reminders.error;

    let remindersSent = 0;
    for (const request of reminders.data ?? []) {
      const marked = await admin
        .from('ride_requests')
        .update({
          schedule_reminder_sent_at: new Date().toISOString(),
          schedule_confirmation_status: request.schedule_confirmation_status === 'not_required'
            ? 'pending'
            : request.schedule_confirmation_status,
          updated_at: new Date().toISOString(),
        })
        .eq('id', request.id)
        .eq('status', 'scheduled')
        .is('schedule_reminder_sent_at', null)
        .select('id')
        .maybeSingle();
      if (marked.error || !marked.data) continue;

      const result = await sendPushToUsers(
        [{ userId: String(request.client_id), appType: 'client' }],
        {
          eventType: 'scheduled_ride_confirmation',
          kind: 'ride_update',
          title: 'Sua viagem está próxima',
          body: 'Manter agenda? Escolha Sim ou Não.',
          data: {
            ride_request_id: request.id,
            scheduled_for: request.scheduled_for,
            screen: 'scheduled_ride',
            action_required: true,
          },
          idempotencyKey: `schedule-reminder:${request.id}`,
          channelId: 'ride_updates',
          dataOnly: true,
        },
      );
      if (result.sent > 0) remindersSent++;
    }

    const due = await admin
      .from('ride_requests')
      .select('*')
      .eq('status', 'scheduled')
      .lte('scheduled_for', now.toISOString())
      .limit(200);
    if (due.error) throw due.error;

    let activated = 0;
    let paymentRequired = 0;
    let confirmationRequired = 0;
    let blocked = 0;
    for (const request of due.data ?? []) {
      const activation = await admin.rpc('activate_scheduled_ride_rpc', {
        p_ride_request_id: request.id,
      });
      if (activation.error) {
        await admin.from('ride_requests').update({
          schedule_status: 'failed',
          schedule_error: activation.error.message,
          schedule_last_attempt_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        }).eq('id', request.id).eq('status', 'scheduled');
        continue;
      }
      const result = activation.data ?? {};
      const current = result.ride_request ?? request;
      if (result.activated === true) {
        activated++;
        await sendOfferPushes(current);
        await sendPushToUsers(
          [{ userId: String(current.client_id), appType: 'client' }],
          {
            eventType: 'scheduled_ride_started',
            kind: 'ride_update',
            title: 'Buscando seu motorista',
            body: 'O horário chegou e a busca da sua viagem foi iniciada.',
            data: { ride_request_id: current.id, screen: 'ride' },
            idempotencyKey: `schedule-started:${current.id}`,
            channelId: 'ride_updates',
          },
        );
      } else if (result.reason === 'confirmation_required') {
        confirmationRequired++;
        await sendPushToUsers(
          [{ userId: String(current.client_id), appType: 'client' }],
          {
            eventType: 'scheduled_ride_confirmation_required',
            kind: 'ride_update',
            title: 'Confirme sua viagem agendada',
            body: 'O horário chegou. Toque em Sim para iniciar a busca do motorista.',
            data: {
              ride_request_id: current.id,
              scheduled_for: current.scheduled_for,
              screen: 'scheduled_ride',
              action_required: true,
            },
            idempotencyKey: `schedule-confirmation-due:${current.id}`,
            channelId: 'ride_updates',
            dataOnly: true,
          },
        );
      } else if (result.reason === 'payment_required') {
        paymentRequired++;
        await sendPushToUsers(
          [{ userId: String(current.client_id), appType: 'client' }],
          {
            eventType: 'scheduled_ride_payment_required',
            kind: 'ride_update',
            title: 'Pagamento necessário',
            body: 'Conclua o pagamento para iniciar a busca da viagem agendada.',
            data: { ride_request_id: current.id, screen: 'payment' },
            idempotencyKey: `schedule-payment:${current.id}`,
            channelId: 'ride_updates',
          },
        );
      } else if (result.reason === 'active_ride') {
        blocked++;
      }
    }

    return json({
      ok: true,
      data: {
        reminders_checked: reminders.data?.length ?? 0,
        reminders_sent: remindersSent,
        due_checked: due.data?.length ?? 0,
        activated,
        confirmation_required: confirmationRequired,
        payment_required: paymentRequired,
        blocked,
      },
    }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({
      error: error instanceof Error ? error.message : 'Falha no processador de agendas.',
    }, 500, corsHeaders);
  }
});
