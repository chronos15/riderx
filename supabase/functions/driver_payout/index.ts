import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import { ensureDriverPayout } from '../_shared/driver_payout.ts';

type JsonMap = Record<string, any>;
const VERSION = '10.46.7';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { user } = await assertUser(req);
    const admin = createAdminClient();
    const body = await req.json().catch(() => ({})) as JsonMap;
    const action = String(body.action ?? 'process_my_pending').toLowerCase();
    if (action !== 'process_my_pending') return json({ error: 'Ação inválida.' }, 400, corsHeaders);
    const driver = await admin.from('drivers').select('id').eq('user_id', user.id).maybeSingle();
    if (driver.error) throw driver.error;
    if (!driver.data) return json({ error: 'Motorista não encontrado.' }, 404, corsHeaders);
    const rows = await admin.from('driver_transfers').select('ride_id')
      .eq('driver_id', driver.data.id)
      .in('status', ['pending','requires_onboarding','failed','processing'])
      .order('created_at').limit(25);
    if (rows.error) throw rows.error;
    const results = [];
    for (const row of rows.data ?? []) {
      results.push(await ensureDriverPayout(admin, String(row.ride_id)));
    }
    return json({ data: { processed: results.length, results, backend_version: VERSION } }, 200, corsHeaders);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return json({ error: `${message} [backend ${VERSION}]` }, 500, corsHeaders);
  }
});
