# Rider X — Etapa 10.20: Stripe exclusivo e repasses Stripe Connect

Esta etapa remove o Mercado Pago do runtime e torna a Stripe o único gateway de
pagamentos online. O repasse ao motorista usa **separate charges and transfers**
do Stripe Connect.

## Regras definitivas de pagamento

| Método | Canal | Momento | Permitido |
| --- | --- | --- | --- |
| Pix | Online | Pré-pago | Sim, Stripe |
| Cartão / Google Pay / Apple Pay | Online | Pré-pago | Sim, Stripe PaymentSheet |
| Pix | Físico | Pós-pago | Sim, confirmado pelo motorista |
| Cartão | Físico | Pós-pago | Sim, maquininha do motorista |
| Dinheiro | Físico | Pós-pago | Sim |
| Qualquer método online | Pós-pago | Não |
| Qualquer método físico | Pré-pago | Não |

## Fluxo financeiro

1. O Cliente cria uma solicitação em `awaiting_payment`.
2. A Stripe recebe o pré-pagamento na conta da plataforma Rider X.
3. O webhook `payment_intent.succeeded` valida valor e transação.
4. Somente após a aprovação a solicitação muda para `searching`.
5. Apenas motoristas com Stripe Connect habilitado recebem corridas online.
6. A corrida é concluída e `finish_ride_rpc` calcula `platform_fee` e
   `driver_earning`.
7. A Edge Function cria uma `Transfer` idempotente para a conta conectada usando
   `source_transaction` e o valor exato de `driver_earning`.
8. A comissão permanece no saldo da plataforma. A tarifa Stripe é assumida pela
   plataforma nesta versão.
9. A Stripe inclui o saldo recebido no calendário de depósito bancário da conta
   conectada, por padrão diário quando permitido para a conta.

Exemplo: corrida de R$ 100,00 e comissão de 15%:

- Cliente paga R$ 100,00.
- Rider X registra R$ 15,00 de comissão.
- Motorista recebe transferência Connect de R$ 85,00.
- A tarifa de processamento Stripe reduz o resultado líquido da plataforma, não
  o valor de R$ 85,00 do motorista.

## Experiência simples para o motorista

O motorista não informa chaves de API, não cria webhook e não configura o
gateway. Em **Conta → Recebimentos e conta bancária**, o Rider X:

1. cria automaticamente a conta conectada;
2. preenche nome, telefone, e-mail e CPF disponíveis no perfil;
3. abre o onboarding hospedado pela Stripe;
4. solicita somente confirmação de identidade e dados bancários exigidos;
5. acompanha o KYC por webhook;
6. libera automaticamente o motorista para corridas online quando
   `transfers_enabled` e `payouts_enabled` estiverem ativos.

O formulário é aberto no navegador seguro, porque a Stripe não permite o
onboarding hospedado dentro de WebView. Links expirados são renovados
automaticamente pelo endpoint de retorno assinado.

## Estrutura adicionada

- `driver_connect_accounts`: conta conectada, KYC, requisitos e situação de
  transferências/depósitos.
- `driver_transfers`: um repasse idempotente por corrida, com falha, tentativa e
  reversão auditáveis.
- `stripe_connect`: status, criação da conta, onboarding e Express Dashboard.
- `stripe_connect_return`: retorno/deep link e renovação segura de Account Link.
- `stripe_payment_webhook`: pagamentos, contas conectadas e transferências.
- `030_stage10_20_stripe_connect_only.sql`: regras, RLS, RPCs e limpeza da
  operação antiga.

Cartões salvos são mantidos pela Stripe e exibidos no PaymentSheet. O Rider X não
armazena PAN, CVV ou token bruto.

## Configuração da plataforma Stripe

No Dashboard Stripe:

1. conclua o perfil da plataforma Connect;
2. configure a marca Rider X em **Connect → Settings**;
3. habilite Brasil e coleta de conta bancária no onboarding;
4. habilite **Cards** e **Pix** nos métodos de pagamento;
5. habilite Google Pay; no iOS, configure também o Merchant ID Apple Pay;
6. mantenha a plataforma responsável por taxas e perdas da integração;
7. configure o calendário padrão dos repasses, preferencialmente diário.

### Secrets obrigatórios

```powershell
npx supabase secrets set STRIPE_SECRET_KEY="sk_test_..." --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_PUBLISHABLE_KEY="pk_test_..." --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_WEBHOOK_SECRET="whsec_..." --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_CONNECT_WEBHOOK_SECRET="whsec_..." --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_ENVIRONMENT="test" --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_MERCHANT_COUNTRY="BR" --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_MERCHANT_DISPLAY_NAME="Rider X" --project-ref SEU_PROJECT_REF
npx supabase secrets set STRIPE_CONNECT_PAYOUT_INTERVAL="daily" --project-ref SEU_PROJECT_REF
npx supabase secrets set RIDERX_PUBLIC_URL="https://seu-dominio.com.br" --project-ref SEU_PROJECT_REF
npx supabase secrets set RIDERX_DRIVER_DEEP_LINK="riderxdriver://stripe-connect-return" --project-ref SEU_PROJECT_REF
```

`STRIPE_CONNECT_STATE_SECRET` é opcional. Sem ele, o backend usa a service role
para assinar o retorno temporário; nenhum segredo é enviado ao aplicativo.

## Webhooks

### Pagamentos da plataforma

URL:

```text
https://SEU_PROJECT_REF.supabase.co/functions/v1/stripe_payment_webhook
```

Eventos:

```text
payment_intent.succeeded
payment_intent.processing
payment_intent.payment_failed
payment_intent.canceled
transfer.created
transfer.updated
transfer.reversed
```

### Eventos das contas conectadas

Use o mesmo URL em um endpoint configurado para **Events on connected accounts**:

```text
account.updated
```

Se esse endpoint tiver outro `whsec_`, grave-o em
`STRIPE_CONNECT_WEBHOOK_SECRET`. O backend valida as duas assinaturas.

## Publicação

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_etapa_10_20_stripe_connect.ps1 `
  -FlutterAction none
```

O script executa `db push`, publica todas as funções afetadas, exclui as funções
legadas do Mercado Pago, remove secrets antigos e atualiza os dois apps.

Para gerar os APKs:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_etapa_10_20_stripe_connect.ps1 `
  -FlutterAction apk
```

## Teste mínimo

1. Motorista abre **Recebimentos** e conclui o onboarding de teste.
2. Confirme `transfers_enabled`, `payouts_enabled` e status `enabled`.
3. Cliente solicita corrida com Pix online e paga.
4. Confirme que nenhum motorista recebeu oferta antes do webhook.
5. Repita com cartão e valide cartão normal, Google Pay e Apple Pay elegíveis.
6. Finalize uma corrida de teste.
7. Confira `driver_transfers.status = transferred` e o valor igual a
   `rides.driver_earning`.
8. Confira a transferência no Dashboard Stripe da plataforma e no Express
   Dashboard do motorista.
9. Faça estorno integral e valide a reversão proporcional do repasse.
10. Execute `sql/verificar_etapa_10_20_stripe_connect.sql`.

## Migração do Mercado Pago

- Código, formulário, webhook e secrets ativos do Mercado Pago são removidos.
- Pagamentos pendentes antigos são cancelados.
- Cartões antigos são excluídos porque não podem ser migrados entre gateways.
- Transações concluídas e migrations históricas permanecem somente para
  auditoria; elas não são usadas em novos pagamentos.

Versões:

- Cliente: `1.0.17+32`
- Motorista: `1.0.5+19`
- Backend financeiro: `10.20`
