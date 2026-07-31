# Rider X — Hotfix Etapa 10.4

Corrige a falha ao criar o checkout online do Mercado Pago e remove
completamente o pagamento online após a corrida.

```text
account_money cannot be excluded
```

## Causa

O payload da preferência tentava adicionar `account_money` em
`payment_methods.excluded_payment_types`. O Checkout Pro não permite excluir
o saldo disponível na conta Mercado Pago.

## Correção

- Remove `account_money` das exclusões de PIX e cartão.
- Mantém as demais exclusões válidas de cada fluxo.
- PIX/cartão online ficam disponíveis apenas no pré-pagamento.
- Pós-pagamento fica disponível somente no canal físico.
- Remove `PIX · Pós · Online` e `Cartão · Pós · Online` do Cliente.
- Remove essas duas capacidades das configurações do Motorista.
- Desabilita capacidades antigas já salvas.
- Valida a regra no app, Edge Function, RPC/matching e banco.
- Corrige o matching para nunca aceitar pós-pagamento online.

O Checkout Pro poderá oferecer saldo da conta Mercado Pago quando essa opção
estiver disponível para o comprador. Essa opção não pode ser ocultada pela API
de preferências.

## Publicação

Na raiz do projeto:

```powershell
npx supabase db push
npx supabase functions deploy request_ride
npx supabase functions deploy create_payment_checkout
```

Atualize os dois aplicativos:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

Versões:

- Cliente `1.0.4+19`
- Motorista `1.0.2+16`
