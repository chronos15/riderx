import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { ensureDriverPayout } from '../_shared/driver_payout.ts';
import { notifyPromotedQueuedRide } from '../_shared/queued_ride.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const operationStartedAt = new Date(Date.now() - 5_000).toISOString();

    const { data, error } = await supabase.rpc('finish_ride_rpc', {
      p_ride_id: body.ride_id,
      p_distance_km: body.distance_km ?? null,
      p_duration_min: body.duration_min ?? null,
      p_finish_lat: body.finish_lat ?? null,
      p_finish_lng: body.finish_lng ?? null,
      p_finish_reason_code: body.finish_reason_code ?? null,
      p_finish_reason_text: body.finish_reason_text ?? null,
    });

    if (error) return json({ error: error.message }, 400, corsHeaders);
    const rideId = String(data?.ride?.id ?? body.ride_id ?? '');
    const admin = createAdminClient();
    let finishedDriverId = String(data?.ride?.driver_id ?? '').trim();
    if (!finishedDriverId && rideId) {
      const { data: finishedRide } = await admin
        .from('rides')
        .select('driver_id')
        .eq('id', rideId)
        .maybeSingle();
      finishedDriverId = String(finishedRide?.driver_id ?? '').trim();
    }

    // Finishing the ride must never be rolled back by a transient payment-provider error.
    // The transfer is idempotent and remains retryable in driver_transfers.
    let transfer: Record<string, unknown> | null = null;
    if (rideId) {
      try {
        transfer = await ensureDriverPayout(admin, rideId);
      } catch (transferError) {
        console.error('[RiderX Payout 10.46] payout after finish', transferError);
        transfer = {
          required: true,
          status: 'failed',
          error: transferError instanceof Error ? transferError.message : String(transferError),
        };
      }
    }

    let queuePromotion: Record<string, unknown> | null = null;
    try {
      queuePromotion = await notifyPromotedQueuedRide(
        admin,
        finishedDriverId || null,
        rideId,
        operationStartedAt,
      );
    } catch (queueError) {
      console.error('[RiderX 10.40.32] queued ride promotion push', queueError);
      queuePromotion = {
        promoted: false,
        error: queueError instanceof Error ? queueError.message : String(queueError),
      };
    }

    const recipients = await rideRecipients(rideId, null);
    const destination = [
      ifClient(recipients.clientId),
      ifDriver(recipients.driverUserId),
    ].filter(Boolean) as Array<{ userId: string; appType: 'client' | 'driver' }>;
    const transferStatus = String((transfer as any)?.transfer?.status ?? (transfer as any)?.status ?? '');
    const push = await sendPushToUsers(destination, {
      eventType: 'ride_completed', kind: 'ride_update', title: 'Corrida finalizada',
      body: data?.ride?.payment_status === 'paid'
        ? transferStatus === 'transferred'
          ? 'A viagem foi concluída e o repasse do motorista foi enviado.'
          : 'A viagem foi concluída. O repasse será processado automaticamente.'
        : 'A viagem foi concluída. Confira o pagamento e o resumo no aplicativo.',
      data: {
        ride_id: rideId,
        screen: data?.ride?.payment_status === 'paid' ? 'ride_summary' : 'payment_receipt',
        status: 'completed',
        payment_status: data?.ride?.payment_status,
        transfer_status: transferStatus,
      },
      idempotencyKey: `ride:${rideId}:completed`,
    });
    return json({ ok: true, user_id: user.id, data, transfer, queuePromotion, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});

function ifClient(userId: string | null) {
  return userId ? { userId, appType: 'client' as const } : null;
}

function ifDriver(userId: string | null) {
  return userId ? { userId, appType: 'driver' as const } : null;
}
