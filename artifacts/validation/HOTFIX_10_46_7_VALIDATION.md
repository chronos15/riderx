# Rider X Hotfix 10.46.7 — Relatório de validação

## Escopo

- correção do `ReferenceError: safeAsaasPayment is not defined` no Pix Asaas do Cliente;
- regularização da carteira do Motorista por cartão Stripe PaymentSheet;
- regularização por saldo Stripe Connect reversível;
- controles administrativos para os novos meios;
- migration, deep link e publicação de webhooks.

## Verificações locais aprovadas

- 37 verificações estruturais do script `verify_hotfix_10_46_7.py`;
- transpilações TypeScript/TSX sem erro sintático em 9 arquivos alterados;
- `AndroidManifest.xml` válido;
- `pubspec.yaml` válido;
- import explícito de `safeAsaasPayment` em `pix_payment_gateway`;
- backend financeiro identificado como `10.46.7`;
- idempotência da criação de PaymentIntent por cartão;
- idempotência das reversões de transferências Stripe;
- RLS da tabela de reversões;
- deep link `riderxdriver://stripe-redirect` registrado;
- webhook Stripe configurado sem validação JWT no Supabase.

## Limites da validação

Não foram executadas cobranças remotas reais porque o ambiente de geração não possui as credenciais Stripe/Asaas, JWTs de teste nem acesso ao projeto Supabase do usuário. A homologação remota deve ser realizada após a aplicação do script no ambiente Sandbox.
