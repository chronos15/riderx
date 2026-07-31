# Rider X — Etapa 10: pagamentos reais

Esta etapa substitui a confirmação simulada por uma operação financeira
auditável. O checkout usa Mercado Pago no primeiro provedor, mas a tabela
`payment_transactions` mantém o domínio independente do gateway.

## O que foi entregue

- PIX e cartão pelo Checkout Transparente, sem sair do app.
- Dinheiro confirmado pelo motorista.
- Idempotência na criação do pagamento e no estorno.
- Webhook com validação HMAC pelo header `x-signature`.
- Conciliação entre provedor, transação local e corrida.
- Estados pendente, em análise, aprovado, recusado, cancelado, estornado e
  contestado.
- Comprovante e atualização em tempo real no Cliente.
- Visão financeira e estorno no painel Admin.
- Push de pagamento aprovado, recusado e estornado.
- Separação entre conclusão da corrida e confirmação financeira.
- Auditoria de finalização com posição, distância restante e motivo.

## Regra dos 500 metros

Ao tocar em **Finalizar corrida**, o Motorista vê a distância restante e precisa
confirmar um dos motivos:

- `Cliente solicitou`;
- `Outros`, com descrição obrigatória.

Até 500 m, a mensagem explicita a finalização antes do ponto final. Acima desse
limite, a confirmação recebe um alerta mais forte. O banco recalcula a distância
com PostGIS e rejeita qualquer tentativa sem localização ou motivo. Uma
finalização a mais de 50 m do destino é marcada como `early_finish`.

## Implantação

Na raiz do projeto:

```powershell
supabase link --project-ref SEU_PROJECT_REF
supabase db push
```

Configure os secrets:

```powershell
supabase secrets set MERCADO_PAGO_ACCESS_TOKEN="APP_USR-..."
supabase secrets set MERCADO_PAGO_PUBLIC_KEY="APP_USR-..."
supabase secrets set MERCADO_PAGO_WEBHOOK_SECRET="SUA_ASSINATURA_SECRETA"
supabase secrets set MERCADO_PAGO_ENVIRONMENT="sandbox"
```

Se houver uma URL/deep link de retorno:

```powershell
supabase secrets set RIDERX_PAYMENT_RETURN_URL="https://seu-dominio/pagamento"
```

Publique as funções:

```powershell
supabase functions deploy finish_ride
supabase functions deploy create_payment_checkout
supabase functions deploy confirm_cash_payment
supabase functions deploy refund_payment
supabase functions deploy payment_webhook --no-verify-jwt
```

O webhook deve ser configurado no evento **Pagamentos** com:

```text
https://SEU_PROJECT_REF.supabase.co/functions/v1/payment_webhook
```

O endpoint é público para o provedor, mas só processa notificações cuja
assinatura HMAC seja válida. O `MERCADO_PAGO_ACCESS_TOKEN` e o
`MERCADO_PAGO_WEBHOOK_SECRET` nunca devem ser colocados no Flutter, React ou em
arquivos `.env` enviados ao Git.

## Homologação

1. Finalize uma corrida escolhida em Pix.
2. Abra **Pagar corrida** no Cliente.
3. Pague pelo QR Code PIX ou formulário seguro de cartão dentro do app.
4. Confirme a mudança para `Pago` no app e no painel.
5. Repita com cartão aprovado e recusado.
6. Em uma corrida com dinheiro, confirme o recebimento pelo Motorista.
7. Estorne uma transação aprovada no Financeiro do painel.
8. Execute `sql/verificar_etapa_10.sql`.

Versões:

- Cliente: `1.0.0+15`;
- Motorista: `1.0.0+14`;
- Painel Admin: `1.0.0`.
