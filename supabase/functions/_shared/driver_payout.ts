import { ensureAsaasDriverPayout } from './asaas_payout.ts';
import { ensureDriverTransfer as ensureStripeDriverTransfer } from './stripe_connect.ts';

export async function ensureDriverPayout(admin: any, rideId: string) {
  const ride = await admin.from('rides')
    .select('id,ride_request_id').eq('id', rideId).maybeSingle();
  if (ride.error) throw ride.error;
  if (!ride.data) throw new Error('Corrida não encontrada para o repasse.');

  const filters = [`ride_id.eq.${rideId}`];
  if (ride.data.ride_request_id) filters.push(`ride_request_id.eq.${ride.data.ride_request_id}`);
  const tx = await admin.from('payment_transactions')
    .select('provider')
    .or(filters.join(','))
    .in('status', ['approved','partially_refunded'])
    .in('payment_purpose', ['ride_fare','route_adjustment'])
    .order('created_at', { ascending: true })
    .limit(1)
    .maybeSingle();
  if (tx.error) throw tx.error;
  if (tx.data?.provider === 'asaas') return ensureAsaasDriverPayout(admin, rideId);
  return ensureStripeDriverTransfer(admin, rideId);
}
