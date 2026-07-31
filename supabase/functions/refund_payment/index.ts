import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { rideRecipients, sendPushToUsers } from '../_shared/push.ts';
import { refundTransaction } from '../_shared/payment_refund.ts';

const VERSION = '10.46.7';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase, user } = await assertUser(req);
    const { data: profile } = await supabase.from('profiles').select('role,status').eq('id', user.id).maybeSingle();
    if (profile?.role !== 'admin' || profile?.status !== 'active') {
      return json({ error: 'Apenas administradores ativos podem estornar pagamentos.' }, 403, corsHeaders);
    }

    const body = await req.json().catch(() => ({}));
    const transactionId = String(body.transaction_id ?? '');
    const admin = createAdminClient();
    const { data: transaction, error } = await admin
      .from('payment_transactions')
      .select('*')
      .eq('id', transactionId)
      .single();
    if (error) throw error;
    if (!['approved', 'partially_refunded'].includes(transaction.status)) {
      return json({ error: 'Somente pagamentos aprovados ou parcialmente estornados podem ser estornados.' }, 409, corsHeaders);
    }
    if (!['stripe', 'asaas'].includes(String(transaction.provider)) || !transaction.provider_payment_id) {
      return json({ error: 'Este pagamento não possui referência válida para estorno online.' }, 409, corsHeaders);
    }

    const refund = await refundTransaction(admin, transaction, 0);

    const recipients = transaction.ride_id
      ? await rideRecipients(transaction.ride_id, null)
      : { clientId: transaction.user_id, driverUserId: null };
    const destinations = [
      recipients.clientId ? { userId: recipients.clientId, appType: 'client' as const } : null,
      recipients.driverUserId ? { userId: recipients.driverUserId, appType: 'driver' as const } : null,
    ].filter(Boolean) as Array<{ userId: string; appType: 'client' | 'driver' }>;
    if (destinations.length) {
      await sendPushToUsers(destinations, {
        eventType: 'payment_refunded',
        kind: 'ride_update',
        title: 'Pagamento estornado',
        body: 'O estorno da corrida foi solicitado com sucesso.',
        data: { ride_id: transaction.ride_id, payment_status: 'refunded', screen: 'payment_receipt' },
        idempotencyKey: `payment:${transaction.id}:refunded`,
      });
    }
    return json({ data: { transaction_id: transaction.id, refund, backend_version: VERSION } }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    const message = error instanceof Error ? error.message : 'Erro ao estornar o pagamento.';
    return json({ error: `${message} [backend ${VERSION}]`, backend_version: VERSION }, 500, corsHeaders);
  }
});
