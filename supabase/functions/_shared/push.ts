import { SignJWT, importPKCS8 } from 'npm:jose@5.9.6';
import { createClient, type SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

export type PushApp = 'client' | 'driver' | 'admin';
export type PushKind = 'ride_offer' | 'ride_update' | 'account';

export interface PushRecipient {
  userId: string;
  appType: PushApp;
}

export interface PushMessage {
  eventType: string;
  kind: PushKind;
  title: string;
  body: string;
  data: Record<string, unknown>;
  idempotencyKey: string;
  channelId?: 'ride_calls' | 'ride_updates' | 'account_updates';
  dataOnly?: boolean;
}

let cachedAccessToken = '';
let accessTokenExpiresAt = 0;

function adminClient(): SupabaseClient {
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!url || !key) throw new Error('Secrets do Supabase indisponiveis para notificacoes.');
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

function firebaseConfig() {
  const projectId = Deno.env.get('FIREBASE_PROJECT_ID')?.trim() ?? '';
  const clientEmail = Deno.env.get('FIREBASE_CLIENT_EMAIL')?.trim() ?? '';
  const privateKey = (Deno.env.get('FIREBASE_PRIVATE_KEY') ?? '').replace(/\\n/g, '\n').trim();
  if (!projectId || !clientEmail || !privateKey) {
    throw new Error('Configure FIREBASE_PROJECT_ID, FIREBASE_CLIENT_EMAIL e FIREBASE_PRIVATE_KEY.');
  }
  return { projectId, clientEmail, privateKey };
}

async function firebaseAccessToken(): Promise<string> {
  if (cachedAccessToken && Date.now() < accessTokenExpiresAt - 60_000) return cachedAccessToken;
  const config = firebaseConfig();
  const key = await importPKCS8(config.privateKey, 'RS256');
  const now = Math.floor(Date.now() / 1000);
  const assertion = await new SignJWT({
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
  })
    .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
    .setIssuer(config.clientEmail)
    .setSubject(config.clientEmail)
    .setAudience('https://oauth2.googleapis.com/token')
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(key);

  const response = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok || !payload.access_token) {
    throw new Error(`Falha OAuth Firebase: ${payload.error_description ?? payload.error ?? response.status}`);
  }
  cachedAccessToken = String(payload.access_token);
  accessTokenExpiresAt = Date.now() + Number(payload.expires_in ?? 3600) * 1000;
  return cachedAccessToken;
}

function stringData(data: Record<string, unknown>) {
  return Object.fromEntries(
    Object.entries(data)
      .filter(([, value]) => value !== undefined && value !== null)
      .map(([key, value]) => [key, typeof value === 'string' ? value : JSON.stringify(value)]),
  );
}

function preferenceAllows(preference: Record<string, unknown> | undefined, kind: PushKind) {
  if (preference?.notifications_enabled === false) return false;
  if (kind === 'ride_offer') return preference?.ride_offers_enabled !== false;
  if (kind === 'ride_update') return preference?.ride_updates_enabled !== false;
  return preference?.account_enabled !== false;
}

function isInvalidToken(status: number, body: string) {
  return status === 404 || body.includes('UNREGISTERED') || body.includes('INVALID_ARGUMENT');
}

async function tokenFingerprint(token: string) {
  const bytes = new TextEncoder().encode(token);
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return [...digest].slice(0, 12).map((value) => value.toString(16).padStart(2, '0')).join('');
}

async function sendOne(token: string, soundEnabled: boolean, message: PushMessage) {
  const config = firebaseConfig();
  const accessToken = await firebaseAccessToken();
  const channelId = message.channelId ?? (message.kind === 'ride_offer' ? 'ride_calls' : 'ride_updates');
  const isRideOffer = message.kind === 'ride_offer' && message.eventType === 'ride_offer_created';
  const dataOnly = isRideOffer || message.dataOnly === true;
  const data = stringData({
    ...message.data,
    title: message.title,
    body: message.body,
    event_type: message.eventType,
    channel_id: channelId,
    sound_enabled: soundEnabled,
  });

  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(config.projectId)}/messages:send`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        message: {
          token,
          // Ofertas são data-only no Android. O service nativo do Motorista
          // cria a heads-up com Aceitar/Recusar mesmo com outro app aberto.
          // Para atualizações comuns, o próprio sistema continua exibindo.
          ...(dataOnly ? {} : {
            notification: { title: message.title, body: message.body },
          }),
          data,
          android: {
            priority: 'HIGH',
            ttl: isRideOffer ? '45s' : '3600s',
            collapse_key: message.idempotencyKey,
            ...(dataOnly ? {} : {
              notification: {
                channel_id: channelId,
                sound: soundEnabled ? 'default' : undefined,
                visibility: 'PUBLIC',
                notification_priority: 'PRIORITY_MAX',
              },
            }),
          },
          // No iOS, mantém alerta visível; a customização nativa acima é
          // específica do Android Motorista.
          apns: {
            headers: {
              'apns-priority': '10',
              'apns-collapse-id': message.idempotencyKey,
            },
            payload: {
              aps: {
                alert: { title: message.title, body: message.body },
                sound: soundEnabled ? 'default' : undefined,
                'content-available': 1,
              },
            },
          },
        },
      }),
    },
  );
  const body = await response.text();
  let providerId = '';
  try { providerId = String(JSON.parse(body).name ?? ''); } catch (_) { /* resposta nao JSON */ }
  return { ok: response.ok, status: response.status, body, providerId };
}

export async function sendPushToUsers(recipients: PushRecipient[], message: PushMessage) {
  const uniqueRecipients = [...new Map(recipients.map((item) => [`${item.userId}:${item.appType}`, item])).values()];
  if (!uniqueRecipients.length) return { sent: 0, failed: 0, skipped: 0 };

  try {
    const supabase = adminClient();
    const userIds = [...new Set(uniqueRecipients.map((item) => item.userId))];
    const [{ data: tokens, error: tokenError }, { data: preferences, error: preferenceError }] = await Promise.all([
      supabase.from('push_device_tokens').select('token,user_id,app_type').in('user_id', userIds).eq('active', true),
      supabase.from('notification_preferences').select('*').in('user_id', userIds),
    ]);
    if (tokenError) throw tokenError;
    if (preferenceError) throw preferenceError;

    const allowed = new Set(uniqueRecipients.map((item) => `${item.userId}:${item.appType}`));
    const preferenceMap = new Map<string, Record<string, unknown>>(
      (preferences ?? []).map((item) => [
        `${item.user_id}:${item.app_type}`,
        item as Record<string, unknown>,
      ]),
    );
    let sent = 0;
    let failed = 0;
    let skipped = 0;

    for (const tokenRow of tokens ?? []) {
      const recipientKey = `${tokenRow.user_id}:${tokenRow.app_type}`;
      if (!allowed.has(recipientKey)) continue;
      const preference = preferenceMap.get(recipientKey);
      if (!preferenceAllows(preference, message.kind)) { skipped++; continue; }

      const fingerprint = await tokenFingerprint(String(tokenRow.token));
      const logKey = `${message.idempotencyKey}:${tokenRow.user_id}:${tokenRow.app_type}:${fingerprint}`;
      const { data: log, error: logError } = await supabase
        .from('push_notification_logs')
        .insert({
          user_id: tokenRow.user_id,
          app_type: tokenRow.app_type,
          event_type: message.eventType,
          title: message.title,
          body: message.body,
          data: message.data,
          idempotency_key: logKey,
          status: 'queued',
        })
        .select('id')
        .maybeSingle();

      if (logError?.code === '23505') { skipped++; continue; }
      if (logError || !log) { failed++; continue; }

      let result: Awaited<ReturnType<typeof sendOne>>;
      try {
        result = await sendOne(String(tokenRow.token), preference?.sound_enabled !== false, message);
      } catch (error) {
        failed++;
        const errorMessage = (error instanceof Error ? error.message : String(error)).slice(0, 1000);
        await supabase.from('push_notification_logs').update({ status: 'failed', error_message: errorMessage }).eq('id', log.id);
        await supabase.from('push_device_tokens').update({ last_error: errorMessage, updated_at: new Date().toISOString() }).eq('token', tokenRow.token);
        continue;
      }
      if (result.ok) {
        sent++;
        await supabase.from('push_notification_logs').update({
          status: 'sent', provider_message_id: result.providerId, sent_at: new Date().toISOString(),
        }).eq('id', log.id);
      } else {
        failed++;
        const errorMessage = result.body.slice(0, 1000);
        await supabase.from('push_notification_logs').update({ status: 'failed', error_message: errorMessage }).eq('id', log.id);
        await supabase.from('push_device_tokens').update({
          active: !isInvalidToken(result.status, result.body), last_error: errorMessage, updated_at: new Date().toISOString(),
        }).eq('token', tokenRow.token);
      }
    }
    return { sent, failed, skipped };
  } catch (error) {
    // Push nunca pode desfazer uma corrida ja confirmada no banco.
    console.error('push_delivery_error', error);
    return { sent: 0, failed: uniqueRecipients.length, skipped: 0, error: error instanceof Error ? error.message : String(error) };
  }
}

export async function rideRecipients(rideId?: string | null, rideRequestId?: string | null) {
  try {
    const supabase = adminClient();
    let clientId: string | null = null;
    let driverId: string | null = null;
    if (rideId) {
      const { data } = await supabase.from('rides').select('client_id,driver_id').eq('id', rideId).maybeSingle();
      clientId = data?.client_id ?? null;
      driverId = data?.driver_id ?? null;
    } else if (rideRequestId) {
      const { data } = await supabase.from('ride_requests').select('client_id,selected_driver_id').eq('id', rideRequestId).maybeSingle();
      clientId = data?.client_id ?? null;
      driverId = data?.selected_driver_id ?? null;
    }
    let driverUserId: string | null = null;
    if (driverId) {
      const { data } = await supabase.from('drivers').select('user_id').eq('id', driverId).maybeSingle();
      driverUserId = data?.user_id ?? null;
    }
    return { clientId, driverUserId };
  } catch (error) {
    console.error('push_recipient_lookup_error', error);
    return { clientId: null, driverUserId: null };
  }
}

export async function offerRecipients(rideRequestId: string) {
  try {
    const supabase = adminClient();
    const { data, error } = await supabase
      .from('ride_offers').select('id,driver_id,visible_until,visible_duration_seconds,distance_to_pickup_km')
      .eq('ride_request_id', rideRequestId).eq('status', 'pending');
    if (error) throw error;
    const driverIds = [...new Set((data ?? []).map((row) => String(row.driver_id)).filter(Boolean))];
    if (!driverIds.length) return [];
    const { data: drivers, error: driverError } = await supabase.from('drivers').select('id,user_id').in('id', driverIds);
    if (driverError) throw driverError;
    const userByDriver = new Map((drivers ?? []).map((driver) => [String(driver.id), String(driver.user_id)]));
    return (data ?? []).map((row) => ({
      offerId: String(row.id),
      driverUserId: userByDriver.get(String(row.driver_id)) ?? '',
      visibleUntil: row.visible_until ? String(row.visible_until) : '',
      visibleDurationSeconds: Number(row.visible_duration_seconds ?? 15),
      distanceToPickupKm: Number(row.distance_to_pickup_km ?? 0),
    })).filter((row) => row.driverUserId);
  } catch (error) {
    console.error('push_offer_recipient_lookup_error', error);
    return [];
  }
}
