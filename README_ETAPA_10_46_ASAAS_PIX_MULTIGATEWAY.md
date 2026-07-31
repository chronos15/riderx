# Etapa 10.46 — Asaas Pix multigateway

## Objetivo

Manter cartões e Pix Stripe disponíveis, adicionar Asaas para Pix de clientes, regularização da carteira e repasses automáticos aos motoristas. O provedor ativo é escolhido no Admin e afeta apenas novas operações.

## Secrets Supabase

- `ASAAS_ENVIRONMENT=sandbox` ou `production`
- `ASAAS_API_KEY`
- `ASAAS_WEBHOOK_TOKEN`

## Funções

- `pix_payment_gateway`: cria, consulta e cancela Pix conforme o provedor selecionado.
- `asaas_webhook`: confirma pagamentos, estornos e transferências.
- `asaas_gateway_admin`: valida a conexão do Admin.
- `driver_payout`: processa/reprocessa repasses.

## Segurança

O aplicativo nunca recebe a chave privada Asaas. A corrida só é liberada após confirmação do webhook. Cada transação guarda seu provedor original e continua sendo estornada pelo mesmo gateway. Repasses usam referência externa e razão financeiro idempotente.

## Ordem

1. Aplicar migration 041.
2. Configurar Secrets.
3. Publicar funções.
4. Configurar webhook Asaas apontando para `/functions/v1/asaas_webhook` e token correspondente.
5. Publicar Admin, Cliente e Motorista.
6. Testar em sandbox.
7. Ativar Asaas no Admin e selecionar os fluxos desejados.
