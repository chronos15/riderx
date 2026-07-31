import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, json } from '../_shared/client.ts';
import { sendPushToUsers, type PushApp } from '../_shared/push.ts';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const appType = String(body.app_type ?? 'client') as PushApp;
    if (!['client', 'driver', 'admin'].includes(appType)) return json({ error: 'Aplicativo inválido.' }, 400, corsHeaders);
    const push = await sendPushToUsers([{ userId: user.id, appType }], {
      eventType: 'push_test', kind: appType === 'driver' ? 'ride_offer' : 'ride_update',
      title: 'Notificações ativadas',
      body: appType === 'driver' ? 'Você receberá as próximas chamadas de corrida aqui.' : 'As atualizações das suas corridas chegarão aqui.',
      data: { screen: 'home', test: true },
      idempotencyKey: `test:${user.id}:${appType}:${Date.now()}`,
      channelId: appType === 'driver' ? 'ride_calls' : 'ride_updates',
    });
    return json({ ok: true, push }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    return json({ error: error instanceof Error ? error.message : 'Erro inesperado.' }, 500, corsHeaders);
  }
});
