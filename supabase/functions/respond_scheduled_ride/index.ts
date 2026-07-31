import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { refundRideRequestPayment } from '../_shared/payment_refund.ts';
import { stripeRequest } from '../_shared/stripe.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);

  try {
    const { user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const rideRequestId = String(body.ride_request_id ?? '').trim();
    const keep = body.keep === true || String(body.action ?? '').toLowerCase() === 'keep';
    if (!rideRequestId) return json({ error: 'Informe a viagem agendada.' }, 400, corsHeaders);

    const admin = createAdminClient();
    const requestResult = await admin
      .from('ride_requests')
      .select('*')
      .eq('id', rideRequestId)
      .eq('client_id', user.id)
      .maybeSingle();
    if (requestResult.error) throw requestResult.error;
    const request = requestResult.data;
    if (!request) return json({ error: 'Viagem agendada não encontrada.' }, 404, corsHeaders);

    let refund: Record<string, unknown> | null = null;
    if (!keep && ['paid', 'approved'].includes(String(request.payment_status ?? '').toLowerCase())) {
      refund = await refundRideRequestPayment(admin, rideRequestId, 0) as Record<string, unknown>;
    } else if (!keep) {
      const pending = await admin
        .from('payment_transactions')
        .select('*')
        .eq('ride_request_id', rideRequestId)
        .in('status', ['pending', 'in_process'])
        .order('created_at', { ascending: false })
        .limit(1)
        .maybeSingle();
      if (pending.error) throw pending.error;
      if (pending.data?.provider === 'stripe' && pending.data?.provider_payment_id) {
        try {
          await stripeRequest(
            `/v1/payment_intents/${encodeURIComponent(String(pending.data.provider_payment_id))}/cancel`,
            { method: 'POST', body: '' },
            `cancel-scheduled-${rideRequestId}`,
          );
        } catch (_) {
          // Um intent já cancelado/expirado não impede a remoção da agenda.
        }
      }
      if (pending.data?.id) {
        await admin.from('payment_transactions').update({
          status: 'cancelled',
          status_detail: 'scheduled_ride_declined',
          updated_at: new Date().toISOString(),
        }).eq('id', pending.data.id);
      }
    }

    const result = await admin.rpc('respond_scheduled_ride_rpc', {
      p_ride_request_id: rideRequestId,
      p_client_id: user.id,
      p_keep: keep,
    });
    if (result.error) throw result.error;

    return json({
      ok: true,
      data: { ...(result.data ?? {}), refund },
    }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({
      error: error instanceof Error ? error.message : 'Não foi possível atualizar a agenda.',
    }, 500, corsHeaders);
  }
});
