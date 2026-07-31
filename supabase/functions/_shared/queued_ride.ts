import type { SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { sendPushToUsers } from './push.ts';

export async function notifyPromotedQueuedRide(
  admin: SupabaseClient,
  driverId: string | null | undefined,
  previousRideId: string | null | undefined,
  activatedAfterIso: string,
) {
  const normalizedDriverId = String(driverId ?? '').trim();
  if (!normalizedDriverId) {
    return { promoted: false, reason: 'driver_missing' };
  }

  let query = admin
    .from('rides')
    .select('id, ride_request_id, client_id, status, activated_at')
    .eq('driver_id', normalizedDriverId)
    .eq('status', 'driver_arriving')
    .gte('activated_at', activatedAfterIso)
    .order('activated_at', { ascending: false })
    .limit(1);

  const previous = String(previousRideId ?? '').trim();
  if (previous) query = query.neq('id', previous);

  const { data: ride, error } = await query.maybeSingle();
  if (error) throw error;
  if (!ride?.id || !ride?.client_id) {
    return { promoted: false, reason: 'queue_empty' };
  }

  // O cancelamento seguro legado coloca o motorista offline depois do update
  // da corrida. Como B foi promovida, o estado final correto continua online.
  const { error: onlineError } = await admin
    .from('drivers')
    .update({ is_online: true, updated_at: new Date().toISOString() })
    .eq('id', normalizedDriverId)
    .eq('approval_status', 'approved');
  if (onlineError) throw onlineError;

  const push = await sendPushToUsers(
    [{ userId: String(ride.client_id), appType: 'client' }],
    {
      eventType: 'queued_ride_promoted',
      kind: 'ride_update',
      title: 'Motorista a caminho',
      body: 'A viagem anterior terminou e o motorista agora segue para o seu embarque.',
      data: {
        ride_id: String(ride.id),
        ride_request_id: String(ride.ride_request_id ?? ''),
        screen: 'active_ride',
        status: 'driver_arriving',
        queued: false,
      },
      idempotencyKey: `ride:${String(ride.id)}:queue_promoted`,
    },
  );

  return { promoted: true, ride_id: String(ride.id), push };
}
