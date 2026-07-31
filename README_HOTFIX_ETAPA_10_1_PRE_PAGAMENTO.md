# Rider X — Etapa 10.1: pré-pagamento e estorno automático

## Fluxo implementado

### PIX e cartão

1. O Cliente confirma rota, categoria e forma de pagamento.
2. A solicitação é criada em `awaiting_payment`.
3. Nenhuma oferta é enviada aos motoristas.
4. O Cliente conclui o checkout do Mercado Pago.
5. O webhook valida o pagamento.
6. Somente após a aprovação, a solicitação muda para `searching`.
7. As ofertas são criadas e notificadas aos motoristas próximos.
8. O valor estimado pago fica travado como valor final da corrida.

### Dinheiro

Dinheiro continua iniciando a busca imediatamente e é confirmado pelo
motorista ao final, pois não existe pré-cobrança online.

## Cancelamentos e estornos

- Sem motorista aceito: estorno integral.
- Busca expirada sem motorista: estorno integral.
- Motorista ou operação cancelou: estorno integral.
- Cliente cancelou depois do aceite: retém a taxa configurada e estorna o
  restante.
- Cliente cancelou depois da chegada: retém a taxa de chegada configurada e
  estorna o restante.
- Falha temporária no provedor: registra `refund_pending` para auditoria.
- Webhook tardio de uma solicitação já encerrada: estorno integral automático.

## Publicação

```powershell
npx supabase db push

npx supabase functions deploy request_ride
npx supabase functions deploy create_payment_checkout
npx supabase functions deploy payment_webhook --no-verify-jwt
npx supabase functions deploy cancel_ride
npx supabase functions deploy expire_ride
npx supabase functions deploy refund_payment
```

As funções existentes de finalização e dinheiro continuam publicadas:

```powershell
npx supabase functions deploy finish_ride
npx supabase functions deploy confirm_cash_payment
```

## Teste mínimo

1. Solicite uma corrida com PIX ou cartão.
2. Confirme que o Motorista ainda não recebeu oferta.
3. Pague no checkout.
4. Confirme que o Cliente mudou para `Buscando motorista`.
5. Confirme que o Motorista recebeu a oferta somente depois do webhook.
6. Cancele antes do aceite e confira estorno integral.
7. Em outra corrida, aceite pelo Motorista e cancele pelo Cliente.
8. Confira no Mercado Pago o estorno parcial e a retenção da taxa.
9. Finalize uma corrida paga e confirme que ambos os apps continuam mostrando
   pagamento aprovado.

## Observações operacionais

- `MERCADO_PAGO_ACCESS_TOKEN`, `MERCADO_PAGO_WEBHOOK_SECRET` e
  `MERCADO_PAGO_ENVIRONMENT` continuam obrigatórios.
- O webhook deve apontar para
  `https://SEU_PROJECT_REF.supabase.co/functions/v1/payment_webhook`.
- Em produção, use credenciais de produção e
  `MERCADO_PAGO_ENVIRONMENT=production`.
