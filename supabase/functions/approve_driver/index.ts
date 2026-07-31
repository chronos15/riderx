import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, json } from '../_shared/client.ts';
import { sendPushToUsers } from '../_shared/push.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { supabase, user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const status = String(body.status ?? '');
    if (!['approved', 'rejected', 'pending'].includes(status)) {
      return json({ error: 'Status de aprovação inválido.' }, 400, corsHeaders);
    }
    const { data, error } = await supabase.rpc('admin_review_driver_rpc', {
      p_driver_id: body.driver_id,
      p_status: status,
      p_reason: body.reason ?? null,
    });
    if (error) return json({ error: error.message }, 400, corsHeaders);
    const { data: driver } = await supabase.from('drivers').select('user_id').eq('id', body.driver_id).maybeSingle();
    const title = status === 'approved' ? 'Cadastro aprovado' : status === 'rejected' ? 'Cadastro precisa de ajustes' : 'Cadastro em análise';
    const bodyText = status === 'approved'
      ? 'Você já pode ficar online e receber corridas.'
      : status === 'rejected'
        ? String(body.reason ?? 'Confira os documentos e dados enviados.')
        : 'Sua análise foi reaberta pela operação.';
    const push = driver?.user_id ? await sendPushToUsers(
      [{ userId: String(driver.user_id), appType: 'driver' }],
      {
        eventType: `driver_${status}`, kind: 'account', title, body: bodyText,
        data: { driver_id: body.driver_id, approval_status: status, screen: 'driver_documents' },
        idempotencyKey: `driver:${body.driver_id}:approval:${status}:${Date.now()}`,
        channelId: 'account_updates',
      },
    ) : { sent: 0, failed: 0, skipped: 0 };
    return json({ ok: true, user_id: user.id, data, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});
