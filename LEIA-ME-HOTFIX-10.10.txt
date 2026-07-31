# Rider X — Hotfix 10.10: credenciais isoladas para carteira

Este hotfix corrige definitivamente o erro do Mercado Pago:

```text
Error invalid domain user email
code: 234
Invalid domain user email for productive customer
```

## Causa confirmada

O Hotfix 10.9 já enviava o e-mail correto da carteira, porém continuava
chamando `/v1/customers` e `/v1/customers/{id}/cards` com o Access Token de
teste usado nos pagamentos novos.

No Mercado Pago existem duas regras independentes no ambiente de homologação:

```text
Pagamento novo PIX/cartão: test@testuser.com + credenciais de teste
Cliente/cartão salvo:       test_payer_<n>@testuser.com + credenciais de produção
```

O código 234 informa exatamente que a API de cliente produtivo recebeu uma
identidade/credencial incompatível.

## O que mudou

- Mantém `MERCADO_PAGO_ACCESS_TOKEN` e `MERCADO_PAGO_PUBLIC_KEY` para PIX e
  cartão novo.
- Adiciona `MERCADO_PAGO_WALLET_ACCESS_TOKEN` e
  `MERCADO_PAGO_WALLET_PUBLIC_KEY` exclusivamente para clientes e cartões
  salvos.
- A carteira usa credenciais de produção da mesma aplicação mesmo quando o
  ambiente geral está como `sandbox`.
- A tokenização para salvar cartão usa a Public Key da carteira e o e-mail
  `test_payer_<n>@testuser.com`.
- O pagamento com cartão salvo usa o Access Token da carteira.
- Consulta, sincronização, cancelamento e estorno escolhem automaticamente a
  credencial usada na criação da transação.
- O webhook aceita a assinatura principal e, opcionalmente, uma assinatura
  produtiva separada em `MERCADO_PAGO_WALLET_WEBHOOK_SECRET`.
- A tela de pagamento novo continua funcionando mesmo se a carteira ainda não
  estiver configurada.
- Erros das Edge Functions são exibidos no app de forma amigável, sem mostrar
  todo o texto interno de `FunctionException`.
- Formas internas repetidas, como duas linhas de Dinheiro, são deduplicadas na
  carteira do app.
- Backend identificado como `10.10`.
- Cliente atualizado para `1.0.7+22`.

## Secrets obrigatórios em homologação

Use os dois pares da **mesma aplicação** Mercado Pago.

### Pagamentos novos

```powershell
npx supabase secrets set MERCADO_PAGO_ACCESS_TOKEN="TEST-SEU_ACCESS_TOKEN"
npx supabase secrets set MERCADO_PAGO_PUBLIC_KEY="TEST-SUA_PUBLIC_KEY"
npx supabase secrets set MERCADO_PAGO_ENVIRONMENT="sandbox"
```

### Carteira e cartões salvos

Copie as credenciais de produção da mesma aplicação em
`Suas integrações > Credenciais de produção`:

```powershell
npx supabase secrets set MERCADO_PAGO_WALLET_ACCESS_TOKEN="APP_USR-SEU_ACCESS_TOKEN_DE_PRODUCAO"
npx supabase secrets set MERCADO_PAGO_WALLET_PUBLIC_KEY="APP_USR-SUA_PUBLIC_KEY_DE_PRODUCAO"
```

Não substitua os secrets principais pelos produtivos. Os dois pares coexistem.

Se o painel do Mercado Pago mostrar uma assinatura diferente para a URL de
produção, configure-a também:

```powershell
npx supabase secrets set MERCADO_PAGO_WALLET_WEBHOOK_SECRET="SUA_ASSINATURA_PRODUTIVA"
```

A assinatura principal continua em:

```powershell
npx supabase secrets set MERCADO_PAGO_WEBHOOK_SECRET="SUA_ASSINATURA_ATUAL"
```

## Publicação

Na raiz do projeto:

```powershell
npx supabase link --project-ref cfrhwerykoipspvuxsvh

npx supabase functions deploy create_payment_checkout
npx supabase functions deploy payment_webhook --no-verify-jwt
npx supabase functions deploy refund_payment
npx supabase functions deploy cancel_ride
npx supabase functions deploy expire_ride
```

Não é necessário executar `db push`.

Como o Flutter agora seleciona uma Public Key diferente para cartões salvos,
é obrigatório atualizar o app Cliente:

```powershell
cd apps\client_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

Sem FVM:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

Para gerar o APK:

```powershell
fvm flutter build apk --release
```

## Webhook no Mercado Pago

Mantenha o evento **Pagamentos** apontando para:

```text
https://cfrhwerykoipspvuxsvh.supabase.co/functions/v1/payment_webhook
```

Se o painel permitir URLs distintas, configure essa URL tanto no modo teste
quanto no modo produção. O Hotfix 10.10 valida as duas assinaturas configuradas.

## Teste obrigatório

1. Publique os cinco componentes indicados acima.
2. Recompile e reinstale o Cliente.
3. Feche e abra o app.
4. Abra **Carteira**.
5. Toque em **Adicionar cartão**.
6. Use um cartão de teste do Mercado Pago.
7. Use titular `APRO` e CPF `12345678909` para simular aprovação.
8. Confirme que o cartão aparece apenas com bandeira, validade e últimos quatro
   dígitos.
9. Crie uma corrida e pague com o cartão salvo, informando o CVV novamente.
10. Sincronize, cancele uma tentativa pendente e valide um estorno de teste.
11. Teste separadamente um cartão novo e PIX.

Cartões de sandbox cadastrados nas versões 10.7, 10.8 ou 10.9 podem precisar
ser cadastrados novamente.

## Diagnóstico rápido

A versão correta aparece nos logs como:

```text
[RiderX Payments 10.10]
```

Se aparecer `backend 10.9`, o deploy não atualizou a função correta.

Se aparecer mensagem pedindo `MERCADO_PAGO_WALLET_ACCESS_TOKEN`, os novos
secrets ainda não foram configurados.

Se voltar o código 234 mesmo com o Hotfix 10.10, confirme que o secret da
carteira começa com `APP_USR-` e pertence exatamente à mesma aplicação da
Public Key produtiva.
