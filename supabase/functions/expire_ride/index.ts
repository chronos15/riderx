import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { refundRideRequestPayment } from '../_shared/payment_refund.ts';
import { sendPushToUsers } from '../_shared/push.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  }

  try {
    const { supabase, user } = await assertUser(req);
    const { data, error } = await supabase.rpc('expire_my_active_ride_rpc');
    if (error) return json({ error: error.message }, 400, corsHeaders);

    const requestId = String(data?.ride_request?.id ?? '');
    if (!requestId) {
      return json({ data: { ...data, refund: null } }, 200, corsHeaders);
    }

    const admin = createAdminClient();
    let refund: Record<string, unknown>;
    try {
      refund = await refundRideRequestPayment(admin, requestId, 0);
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

    await sendPushToUsers(
      [{ userId: user.id, appType: 'client' }],
      {
        eventType: 'ride_search_expired',
        kind: 'ride_update',
        title: 'Nenhum motorista disponível',
        body: refund.status === 'refunded'
          ? 'A busca terminou e o pagamento foi estornado integralmente.'
          : 'A busca terminou. Confira a situação do estorno no aplicativo.',
        data: {
          ride_request_id: requestId,
          payment_status: refund.status,
          screen: 'payment_receipt',
          status: 'expired',
        },
        idempotencyKey: `ride-request:${requestId}:expired`,
      },
    );

    const refreshedRequest = (
      await admin.from('ride_requests').select('*').eq('id', requestId).maybeSingle()
    ).data;
    return json({
      data: {
        ...data,
        ride_request: refreshedRequest ?? data?.ride_request,
        refund,
      },
    }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({
      error: error instanceof Error ? error.message : 'Erro ao encerrar a busca.',
    }, 500, corsHeaders);
  }
});
