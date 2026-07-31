import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import {
  createConnectStateToken,
  createHostedOnboardingLink,
  verifyConnectStateToken,
} from '../_shared/stripe_connect.ts';

function page(title: string, message: string, deepLink: string, ok = true) {
  const icon = ok ? '✓' : '!';
  return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title><style>body{font-family:system-ui,-apple-system,sans-serif;background:#080a0d;color:#fff;margin:0;display:grid;min-height:100vh;place-items:center}.card{width:min(420px,calc(100% - 40px));background:#12161c;border:1px solid #252b34;border-radius:24px;padding:28px;box-sizing:border-box}.mark{width:54px;height:54px;border-radius:18px;background:${ok ? '#2563eb' : '#b91c1c'};display:grid;place-items:center;font-size:28px}h1{font-size:25px;margin:20px 0 10px}p{color:#aeb7c4;line-height:1.55}a{display:block;text-align:center;background:#2563eb;color:white;text-decoration:none;padding:15px;border-radius:15px;margin-top:24px;font-weight:600}</style></head><body><main class="card"><div class="mark">${icon}</div><h1>${title}</h1><p>${message}</p><a href="${deepLink}">Voltar ao Rider X Motorista</a></main>${ok ? `<script>setTimeout(()=>location.href=${JSON.stringify(deepLink)},700)</script>` : ''}</body></html>`;
}

serve(async (req) => {
  const url = new URL(req.url);
  const result = url.searchParams.get('result') ?? 'return';
  const deepLink = Deno.env.get('RIDERX_DRIVER_DEEP_LINK')?.trim() ||
    'riderxdriver://stripe-connect-return';

  if (result === 'refresh') {
    try {
      const accountId = await verifyConnectStateToken(url.searchParams.get('state') ?? '');
      const supabaseUrl = Deno.env.get('SUPABASE_URL')?.replace(/\/$/, '') ?? '';
      if (!supabaseUrl) throw new Error('SUPABASE_URL não configurada.');
      const nextState = await createConnectStateToken(accountId);
      const returnUrl = `${supabaseUrl}/functions/v1/stripe_connect_return?result=return`;
      const refreshUrl = `${supabaseUrl}/functions/v1/stripe_connect_return?result=refresh&state=${encodeURIComponent(nextState)}`;
      const link = await createHostedOnboardingLink(accountId, returnUrl, refreshUrl);
      return new Response(null, { status: 303, headers: { Location: link.url, 'Cache-Control': 'no-store' } });
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Não foi possível renovar a configuração.';
      return new Response(page('Sessão expirada', `${message} Volte ao aplicativo e toque em continuar configuração.`, deepLink, false), {
        status: 400,
        headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' },
      });
    }
  }

  return new Response(page(
    'Configuração recebida',
    'Volte ao Rider X Motorista. O aplicativo atualizará automaticamente a situação dos seus recebimentos.',
    deepLink,
  ), { headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' } });
});
