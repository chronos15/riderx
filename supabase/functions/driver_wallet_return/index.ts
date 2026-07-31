import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';

serve((req) => {
  const url = new URL(req.url);
  const success = url.searchParams.get('result') === 'success';
  const title = success ? 'Pagamento iniciado' : 'Pagamento não concluído';
  const message = success
    ? 'A Stripe recebeu sua solicitação. O saldo será atualizado automaticamente após a confirmação do pagamento.'
    : 'Nenhuma cobrança foi concluída. Você pode voltar ao aplicativo e tentar novamente.';
  return new Response(`<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title><style>body{font-family:system-ui,-apple-system,sans-serif;background:#f5f5f5;margin:0;display:grid;place-items:center;min-height:100vh;color:#111}.card{width:min(430px,calc(100% - 32px));background:#fff;border:1px solid #ddd;border-radius:22px;padding:28px;box-sizing:border-box}h1{font-size:25px;margin:0 0 12px}p{line-height:1.55;color:#555;margin:0 0 24px}.badge{display:inline-flex;padding:7px 11px;border-radius:999px;background:#eee;font-size:13px;margin-bottom:18px}button{width:100%;border:0;border-radius:14px;background:#111;color:#fff;padding:15px;font-weight:650;font-size:16px}</style></head><body><main class="card"><span class="badge">Rider X Motorista</span><h1>${title}</h1><p>${message}</p><button onclick="window.close()">Voltar ao aplicativo</button></main></body></html>`, {
    headers: { 'content-type': 'text/html; charset=utf-8' },
  });
});
