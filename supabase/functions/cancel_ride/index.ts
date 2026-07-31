import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { refundRideRequestPayment } from '../_shared/payment_refund.ts';
import { notifyPromotedQueuedRide } from '../_shared/queued_ride.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const operationStartedAt = new Date(Date.now() - 5_000).toISOString();

    const recipients = await rideRecipients(body.ride_id ?? null, body.ride_request_id ?? null);
    const { data: profile } = await supabase.from('profiles').select('role').eq('id', user.id).maybeSingle();
    const isAdmin = profile?.role === 'admin';
    const admin = createAdminClient();
    const targetRideId = String(body.ride_id ?? '').trim();
    const targetRequestId = String(body.ride_request_id ?? '').trim();
    let rideBeforeCancellation: { id?: string; driver_id?: string; status?: string } | null = null;
    if (targetRideId || targetRequestId) {
      let beforeQuery = admin
        .from('rides')
        .select('id, driver_id, status')
        .limit(1);
      beforeQuery = targetRideId
        ? beforeQuery.eq('id', targetRideId)
        : beforeQuery.eq('ride_request_id', targetRequestId);
      const { data: rideBefore, error: rideBeforeError } = await beforeQuery.maybeSingle();
      if (rideBeforeError) throw rideBeforeError;
      rideBeforeCancellation = rideBefore;
    }
    const result = isAdmin && body.ride_id
      ? await supabase.rpc('admin_cancel_ride_secure_rpc', {
          p_ride_id: body.ride_id,
          p_reason: body.reason ?? body.reason_text ?? 'Cancelada pelo administrador',
        })
      : await supabase.rpc('cancel_ride_secure_rpc', {
          p_ride_request_id: body.ride_request_id ?? null,
          p_ride_id: body.ride_id ?? null,
          p_reason_code: body.reason_code ?? 'other',
          p_reason_text: body.reason_text ?? body.reason ?? null,
        });
    const { data, error } = result;

    if (error) return json({ error: error.message }, 400, corsHeaders);
    const requestId = String(
      data?.ride_request?.id ??
      body.ride_request_id ??
      '',
    );
    const cancellationFee = Number(data?.cancellation?.fee_amount ?? 0);
    let refund: Record<string, unknown> | null = null;
    if (requestId) {
      try {
        refund = await refundRideRequestPayment(admin, requestId, cancellationFee);
      } catch (refundError) {
        const message = refundError instanceof Error
          ? refundError.message
          : String(refundError);
        await admin.from('ride_requests').update({
          payment_status: 'refund_pending',
          payment_error: message.slice(0, 500),
          updated_at: new Date().toISOString(),
        }).eq('id', requestId);
        refund = { required: true, status: 'refund_pending', error: message };
      }
    }
    const refreshedRequest = requestId
      ? (await admin.from('ride_requests').select('*').eq('id', requestId).maybeSingle()).data
      : null;
    let queuePromotion: Record<string, unknown> | null = null;
    const cancelledRideId = String(data?.ride?.id ?? body.ride_id ?? '');
    let affectedDriverId = String(
      data?.ride?.driver_id ?? rideBeforeCancellation?.driver_id ?? '',
    ).trim();
    try {
      if (!affectedDriverId && cancelledRideId) {
        const { data: cancelledRide } = await admin
          .from('rides')
          .select('driver_id')
          .eq('id', cancelledRideId)
          .maybeSingle();
        affectedDriverId = String(cancelledRide?.driver_id ?? '').trim();
      }
      queuePromotion = rideBeforeCancellation?.status === 'queued'
        ? { promoted: false, reason: 'cancelled_queued_ride' }
        : await notifyPromotedQueuedRide(
            admin,
            affectedDriverId,
            cancelledRideId,
            operationStartedAt,
          );
    } catch (queueError) {
      console.error('[RiderX 10.40.32] queued ride cancellation promotion push', queueError);
      queuePromotion = {
        promoted: false,
        error: queueError instanceof Error ? queueError.message : String(queueError),
      };
    }

    // O cancelamento legado do motorista força is_online=false. Quando ainda
    // existe A (B cancelada) ou B já foi promovida (A cancelada), o motorista
    // deve continuar operacional e recebendo localização/ofertas.
    let onlineRecovery: Record<string, unknown> | null = null;
    if (affectedDriverId) {
      try {
        const { data: remainingRide, error: remainingRideError } = await admin
          .from('rides')
          .select('id')
          .eq('driver_id', affectedDriverId)
          .in('status', ['accepted', 'driver_arriving', 'driver_arrived', 'in_progress'])
          .limit(1)
          .maybeSingle();
        if (remainingRideError) throw remainingRideError;
        if (remainingRide?.id) {
          const { error: onlineError } = await admin
            .from('drivers')
            .update({ is_online: true, updated_at: new Date().toISOString() })
            .eq('id', affectedDriverId)
            .eq('approval_status', 'approved');
          if (onlineError) throw onlineError;
          onlineRecovery = { restored: true, active_ride_id: String(remainingRide.id) };
        } else {
          onlineRecovery = { restored: false, reason: 'no_remaining_active_ride' };
        }
      } catch (onlineRecoveryError) {
        console.error('[RiderX 10.40.32] driver online recovery', onlineRecoveryError);
        onlineRecovery = {
          restored: false,
          error: onlineRecoveryError instanceof Error
            ? onlineRecoveryError.message
            : String(onlineRecoveryError),
        };
      }
    }

    const rideKey = String(body.ride_id ?? body.ride_request_id ?? 'unknown');
    const destination = [] as Array<{ userId: string; appType: 'client' | 'driver' }>;
    if (recipients.clientId && recipients.clientId !== user.id) destination.push({ userId: recipients.clientId, appType: 'client' });
    if (recipients.driverUserId && recipients.driverUserId !== user.id) destination.push({ userId: recipients.driverUserId, appType: 'driver' });
    const push = await sendPushToUsers(destination, {
      eventType: 'ride_cancelled', kind: 'ride_update', title: 'Corrida cancelada',
      body: isAdmin ? 'A corrida foi cancelada pela operação.' : 'A outra parte cancelou esta corrida.',
      data: { ride_id: body.ride_id, ride_request_id: body.ride_request_id, screen: 'home', status: 'cancelled' },
      idempotencyKey: `ride:${rideKey}:cancelled`,
    });
    return json({
      ok: true,
      user_id: user.id,
      data: {
        ...data,
        ride_request: refreshedRequest ?? data?.ride_request,
        refund,
      },
      queuePromotion,
      onlineRecovery,
      push,
    }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});
