# Rider X — Hotfix 10.17

Este hotfix estabiliza a gestão da Carteira e substitui o checkout hospedado da
Stripe pelo PaymentSheet nativo no app Cliente.

## Problemas corrigidos

### CPF/CNPJ em contas antigas

A tela atualizava o `Future<ProfileModel?>` dentro de um `setState` usando uma
closure de expressão. Como a atribuição devolvia o próprio `Future`, o callback
de `setState` também devolvia um `Future`, o que viola o contrato síncrono do
Flutter.

Agora todas as atualizações de `Future` usam callbacks em bloco, sem retorno. A
consulta e o cadastro do documento também possuem timeout para não deixar a
tela presa em rede instável.

### Adicionar PIX na Carteira

A recarga da lista repetia o mesmo padrão inválido:

```dart
setState(() => future = service.paymentMethods());
```

Agora a atribuição é síncrona e não retorna o `Future`:

```dart
setState(() {
  future = service.paymentMethods();
});
```

### Exclusão em loading infinito

- Corrigida a reconstrução da lista após a exclusão.
- A chamada do app possui timeout.
- As requisições ao Mercado Pago possuem timeout no backend.
- O indicador de operação é sempre encerrado em `finally`.
- Cartão removido no provedor continua sendo tratado como exclusão concluída.

### Escolha do processamento do cartão

Ao tocar em **Pagar com cartão**, o Cliente vê primeiro:

- **Padrão** — cartão salvo ou formulário seguro já usado pelo Rider X;
- **Stripe** — abre o PaymentSheet nativo da Stripe.

A opção Stripe apresenta, conforme disponibilidade do aparelho e da conta:

- cartão de crédito/débito;
- Google Pay no Android;
- Apple Pay no iOS.

O checkout da Stripe não abre mais navegador ou WebView.

## Segurança do fluxo Stripe

- O app recebe somente a chave publicável e o `client_secret` do PaymentIntent.
- A chave secreta permanece apenas nas Edge Functions.
- O valor é calculado a partir da corrida no banco.
- O PaymentIntent contém metadados da transação, solicitação, corrida e usuário.
- A busca por motorista depende da confirmação financeira no backend.
- O webhook é a fonte de verdade para sucesso, falha, processamento e
  cancelamento.
- Pagamentos hospedados criados pelo Hotfix 10.16 continuam conciliáveis.

## Secrets obrigatórios

Use chaves do mesmo modo, teste ou produção:

```powershell
npx supabase secrets set STRIPE_SECRET_KEY="sk_test_..." `
  --project-ref cfrhwerykoipspvuxsvh

npx supabase secrets set STRIPE_PUBLISHABLE_KEY="pk_test_..." `
  --project-ref cfrhwerykoipspvuxsvh

npx supabase secrets set STRIPE_WEBHOOK_SECRET="whsec_..." `
  --project-ref cfrhwerykoipspvuxsvh

npx supabase secrets set STRIPE_ENVIRONMENT="test" `
  --project-ref cfrhwerykoipspvuxsvh

npx supabase secrets set STRIPE_MERCHANT_COUNTRY="BR" `
  --project-ref cfrhwerykoipspvuxsvh

npx supabase secrets set STRIPE_MERCHANT_DISPLAY_NAME="Rider X" `
  --project-ref cfrhwerykoipspvuxsvh
```

Para Apple Pay:

```powershell
npx supabase secrets set `
  STRIPE_APPLE_MERCHANT_ID="merchant.com.insiders.riderx" `
  --project-ref cfrhwerykoipspvuxsvh
```

O mesmo Merchant ID precisa existir no Apple Developer, estar selecionado na
capability Apple Pay do Runner e estar configurado na Stripe.

## Webhook Stripe

Endpoint:

```text
https://cfrhwerykoipspvuxsvh.supabase.co/functions/v1/stripe_payment_webhook
```

Eventos principais:

```text
payment_intent.succeeded
payment_intent.payment_failed
payment_intent.processing
payment_intent.canceled
```

Para conciliar sessões antigas do 10.16, podem permanecer marcados:

```text
checkout.session.completed
checkout.session.async_payment_succeeded
checkout.session.async_payment_failed
checkout.session.expired
```

## Publicação

O Hotfix 10.17 deve ser aplicado sobre o 10.16. Não há migration nova.

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_17.ps1 `
  -FlutterAction none
```

Depois recompile o app Cliente:

```powershell
cd apps\client_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

Para APK:

```powershell
fvm flutter build apk --release
```

No iOS:

```bash
cd apps/client_app
flutter clean
flutter pub get
cd ios
pod install
cd ..
flutter run
```

## Teste mínimo

1. Em uma conta antiga, cadastre CPF/CNPJ uma única vez.
2. Abra novamente o perfil e confirme que o documento está somente leitura.
3. Na Carteira, adicione PIX e confirme que a lista recarrega sem tela vermelha.
4. Exclua PIX, Dinheiro e um cartão; o loading deve sempre terminar.
5. Inicie uma corrida com cartão online.
6. Escolha **Padrão** e teste cartão novo e salvo.
7. Repita escolhendo **Stripe**.
8. No Android, confirme Google Pay no PaymentSheet quando elegível.
9. No iOS, confirme Apple Pay quando o Merchant ID estiver habilitado.
10. Cancele o PaymentSheet e confirme que o app volta sem cobrar e sem travar.
11. Aprove um pagamento e confirme a busca por motorista somente depois do
    webhook.
12. Cancele uma corrida paga e valide estorno integral ou parcial.

## Versões

- App Cliente: `1.0.14+29`
- Backend de pagamentos: `10.17`
- Banco: permanece na migration `028_stage10_16_profile_tax_document.sql`
