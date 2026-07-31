# Rider X Hotfix 10.46.7

## Objetivo

Corrige o erro do Pix Asaas no app Cliente (`safeAsaasPayment is not defined`) e amplia a regularização da carteira do Motorista com:

- cartão de crédito pelo Stripe PaymentSheet;
- saldo disponível da conta Stripe Connect;
- Pix pelo provedor selecionado no Admin;
- boleto Stripe já existente.

## Correção do Pix Cliente

`pix_payment_gateway` utilizava `safeAsaasPayment(...)` sem importar a função compartilhada. A Edge Function agora importa a função corretamente e identifica o backend como `10.46.7`.

## Cartão na carteira do Motorista

A Edge Function `driver_wallet` cria um PaymentIntent exclusivo e idempotente, devolve somente o `client_secret` e a chave publicável e o app abre o Stripe PaymentSheet nativo. O cartão não é persistido no Rider X.

A confirmação ocorre por duas rotas idempotentes:

1. `stripe_payment_webhook`;
2. consulta de `refresh_topup` após o fechamento do PaymentSheet.

## Uso do saldo Stripe Connect

O Rider X consulta o saldo BRL disponível da conta conectada e cruza esse valor com transferências Stripe anteriores ainda reversíveis. O valor utilizável é o menor entre:

- saldo disponível remoto da conta conectada;
- saldo restante das transferências locais que podem ser revertidas.

Cada reversão usa uma chave de idempotência por regularização e transferência. A tabela `driver_wallet_stripe_reversals` registra o vínculo entre regularização, repasse e reversão Stripe. A carteira só é creditada após o total solicitado estar registrado.

Esse recurso não cria um débito arbitrário na conta conectada. Ele recupera valores de transferências anteriores realizadas pela plataforma para a conta do motorista.

## Banco

Nova migration:

```text
supabase/migrations/046_hotfix_10_46_7_driver_wallet_card_stripe_balance.sql
```

Ela adiciona:

- `driver_wallet_card_enabled`;
- `driver_wallet_stripe_balance_enabled`;
- métodos `card` e `stripe_balance`;
- tabela `driver_wallet_stripe_reversals`;
- RPC de registro idempotente das reversões;
- RPCs atualizadas de criação, liquidação e resumo da carteira.

## Admin

Em:

```text
Operação e tarifas → Despacho e plataforma → Carteira dos motoristas
```

foram adicionadas as opções:

- Pagamento por cartão;
- Usar saldo Stripe.

## Aplicação

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_7.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh
```

O comando preserva os Secrets atuais. Para publicá-los novamente, informe os parâmetros correspondentes:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_7.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox `
  -AsaasApiKey "SUA_ASAAS_API_KEY" `
  -AsaasWebhookToken "SEU_ASAAS_WEBHOOK_TOKEN" `
  -StripeSecretKey "sk_test_..." `
  -StripePublishableKey "pk_test_..." `
  -StripeWebhookSecret "whsec_..." `
  -StripeConnectWebhookSecret "whsec_..."
```

## Webhook Stripe

A função deve permanecer sem verificação JWT:

```text
https://cfrhwerykoipspvuxsvh.supabase.co/functions/v1/stripe_payment_webhook
```

Eventos necessários para o fluxo da carteira:

- `payment_intent.succeeded`;
- `payment_intent.processing`;
- `payment_intent.payment_failed`;
- `payment_intent.canceled`;
- eventos de transferências e contas conectadas já utilizados pelo Rider X.

## Nova build do Motorista

O app Motorista recebeu `flutter_stripe` e um novo deep link. É obrigatório gerar nova build:

```powershell
cd .\apps\driver_app
flutter clean
flutter pub get
flutter run
```

## Teste mínimo

1. Gere Pix no Cliente e confirme que o erro `safeAsaasPayment is not defined` desapareceu.
2. No Motorista, abra Carteira da plataforma.
3. Gere uma regularização por cartão e conclua no PaymentSheet.
4. Confirme que a carteira e o histórico mostram `Pago`.
5. Com uma conta Stripe conectada e saldo reversível, use `Usar saldo da conta Stripe`.
6. Confirme no Dashboard Stripe a reversão da transferência e no Rider X o lançamento `Regularização com saldo da conta Stripe`.
