# Rider X — Etapa 10.2: pagamentos híbridos e matching compatível

Esta evolução separa o pagamento da corrida em três dimensões:

- Método: `pix`, `card` ou `cash`.
- Momento: `prepaid` ou `postpaid`.
- Canal: `online` ou `physical`.

Dinheiro é sempre físico. As combinações válidas são:

| Método | Pré online | Pós online | Pré físico | Pós físico |
| --- | --- | --- | --- | --- |
| PIX | Sim | Sim | Sim | Sim |
| Cartão | Sim | Sim | Sim | Sim |
| Dinheiro | Não | Não | Sim | Sim |

## Regras operacionais

- Online + pré: o cliente paga pelo Mercado Pago antes do matching.
- Online + pós: o matching começa normalmente e o checkout é liberado após a corrida.
- Físico + pré: o motorista é encontrado, cobra no embarque e confirma no app antes de iniciar.
- Físico + pós: o motorista cobra e confirma depois da finalização.
- PIX/cartão físico exigem TxID, NSU ou referência com ao menos quatro caracteres.
- A confirmação física grava motorista, usuário, horário, referência, corrida e evento de auditoria.
- A chave PIX e a identificação da maquininha são copiadas para um snapshot da corrida. Mudanças futuras do motorista não alteram corridas já aceitas.

## Matching seguro

O motorista configura as combinações aceitas em:

`Configurações do app → Pagamentos aceitos`

O servidor valida a compatibilidade em três pontos:

1. criação/reativação da oferta;
2. mudança de preferências do motorista;
3. aceite transacional da corrida.

Uma corrida incompatível não é exibida nem pode ser aceita por chamada adulterada.

## Publicação

Na raiz do projeto:

```powershell
npx supabase db push

npx supabase functions deploy request_ride
npx supabase functions deploy create_payment_checkout
npx supabase functions deploy payment_webhook --no-verify-jwt
npx supabase functions deploy confirm_driver_payment
npx supabase functions deploy finish_ride
npx supabase functions deploy cancel_ride
npx supabase functions deploy expire_ride
```

Depois atualize os apps:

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

## Ordem de teste recomendada

1. No Motorista, abra as configurações e salve as combinações aceitas.
2. Para PIX físico, informe a chave; para cartão físico, identifique a maquininha.
3. Coloque o motorista online.
4. No Cliente, escolha método, momento e canal.
5. Confirme que somente um motorista compatível recebe a chamada.
6. Teste os quatro fluxos: online pré, online pós, físico pré e físico pós.
7. Para PIX/cartão físico, confirme que o app exige TxID/NSU.
8. Valide a transação no painel Financeiro, incluindo canal, momento e fonte da confirmação.

Versões:

- Cliente: `1.0.2+17`
- Motorista: `1.0.1+15`

