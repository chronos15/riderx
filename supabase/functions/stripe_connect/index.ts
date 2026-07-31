import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { corsHeaders } from '../_shared/cors.ts';
import { assertUser, createAdminClient, json } from '../_shared/client.ts';
import {
  createDriverLoginLink,
  createDriverOnboardingLink,
  ensureDriverConnectAccount,
  processPendingDriverTransfers,
  retrieveAndPersistConnectAccount,
} from '../_shared/stripe_connect.ts';

const VERSION = '10.21';

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405, corsHeaders);
  try {
    const { user } = await assertUser(req);
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? 'status');
    const admin = createAdminClient();

    const ensured = await ensureDriverConnectAccount(admin, user);
    let data: Record<string, unknown>;
    if (action === 'onboarding_link') {
      data = await createDriverOnboardingLink(admin, user);
    } else if (action === 'dashboard_link') {
      data = await createDriverLoginLink(admin, user);
    } else {
      const synced = await retrieveAndPersistConnectAccount(
        admin,
        ensured.account.id,
        String(ensured.local.driver_id),
        user.id,
      );
      const retries = synced.local.transfers_enabled
        ? await processPendingDriverTransfers(admin, String(synced.local.driver_id))
        : [];
      data = { account: synced.local, pending_transfers_processed: retries.length };
    }

    return json({ data: { ...data, backend_version: VERSION } }, 200, corsHeaders);
  } catch (error) {
    if (error instanceof Response) return error;
    const message = error instanceof Error ? error.message : String(error);
    console.error(`[RiderX Stripe Connect ${VERSION}]`, message);
    return json({ error: message }, 500, corsHeaders);
  }
});
