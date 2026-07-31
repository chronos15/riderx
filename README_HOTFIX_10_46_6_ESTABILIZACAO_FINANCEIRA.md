# Rider X — Hotfix 10.46.6

## Estabilização financeira definitiva

Esta entrega consolida o fluxo multigateway iniciado na Etapa 10.46 e mantém o
Stripe para cartão/boleto e o Asaas para Pix conforme a configuração do painel.

## Escopo entregue

### Pix da corrida e cobrança complementar

- criação idempotente por `externalReference`;
- recuperação de cobrança quando a resposta da API é perdida;
- recuperação do QR Code Pix;
- validação de valor, cliente Asaas e referência externa;
- sincronização pelo aplicativo quando o webhook atrasar;
- cobrança complementar vinculada ao provedor da tarifa original;
- aplicação da nova rota somente depois da confirmação financeira;
- proteção contra regressão de status causada por eventos fora de ordem.

### Carteira do motorista

- Pix Asaas idempotente mesmo depois de timeout no aplicativo;
- conciliação da cobrança com o razão da carteira;
- proteção contra crédito duplicado;
- estornos totais e parciais da regularização com reversão do crédito no razão;
- campos de estorno da carteira adicionados explicitamente pela migration;
- persistência do status real retornado pelo Asaas;
- manutenção do boleto via Stripe.

### Webhook Asaas

- evento persistido antes da resposta HTTP 200;
- autenticação pelo cabeçalho `asaas-access-token`;
- fila interna durável com tentativas, agendamento e `dead_letter`;
- processamento baseado no estado canônico consultado na API do Asaas;
- prevenção de processamento concorrente recente;
- eventos ainda sem registro local permanecem recuperáveis;
- falhas internas de conciliação não interrompem novamente a fila do Asaas.

### Estornos e repasses

- estados `refund_pending`, `partially_refunded` e `refunded` conciliados;
- referência cumulativa determinística para múltiplos estornos parciais;
- ajuste do repasse do motorista antes ou depois da transferência;
- ações de estorno de repasse registradas por chave única, sem duplicação em retries;
- retenção pendente finalizada em uma única transação no PostgreSQL;
- atualização do saldo da carteira quando o repasse já saiu;
- recuperação de transferências Asaas por referência externa.

### Painel administrativo

Em **Financeiro**, foram adicionados:

- diagnóstico de integridade financeira;
- webhooks aguardando processamento;
- divergências entre pagamento e corrida;
- Pix pago sem lançamento na carteira;
- status local e status do gateway;
- erro persistido de conciliação;
- botão **Reconciliar agora**;
- estorno de transações Stripe ou Asaas;
- exportação CSV com referências do provedor.

## Banco de dados

Nova migration:

```text
supabase/migrations/045_hotfix_10_46_6_financial_stabilization.sql
```

Ela adiciona observabilidade, fila de retentativa, índices e as RPCs:

```text
admin_financial_integrity_report_rpc
reverse_driver_wallet_topup_rpc
register_unsettled_driver_payout_refund_rpc
finalize_pending_driver_payout_refund_rpc
```

Também substitui as rotinas de liquidação e reversão por versões idempotentes,
que respeitam o provedor real e registram a reversão antes de avançar o status
local para `partially_refunded` ou `refunded`.

## Publicação

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_6.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

Para validar e conciliar também pelo script, informe uma sessão de administrador:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_6.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox `
  -SupabaseAnonKey "SUA_ANON_KEY" `
  -AdminJwt "JWT_DE_UM_ADMIN_ATIVO"
```

## Homologação real no Sandbox

O script abaixo não cria usuários nem corridas. Ele utiliza registros de teste já
existentes para evitar alterar a lógica operacional do Rider X.

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\test_financial_flow_10_46_6.ps1 `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -SupabaseAnonKey "SUA_ANON_KEY" `
  -AdminJwt "JWT_ADMIN" `
  -ClientJwt "JWT_CLIENTE" `
  -DriverJwt "JWT_MOTORISTA" `
  -RideRequestId "UUID_DA_SOLICITACAO_AGUARDANDO_PIX" `
  -RouteChangeId "UUID_DA_ALTERACAO_COM_DIFERENCA" `
  -ConfirmSandboxPayments `
  -AsaasApiKey "SUA_API_KEY_SANDBOX"
```

Para testar também um estorno total de corrida e a reversão do Pix da carteira, acrescente:

```powershell
-RefundTransactionId "UUID_DA_TRANSACAO_ASAAS_APROVADA" `
-RefundWalletTopup
```

Para estorno parcial da regularização, acrescente também:

```powershell
-WalletTopupRefundAmount 0.50
```

O teste cobre:

1. saúde da API Key e do webhook;
2. criação e idempotência do Pix da corrida;
3. criação e idempotência da cobrança complementar;
4. criação e idempotência do Pix da carteira;
5. confirmação das cobranças no Sandbox, quando solicitada;
6. webhook e conciliação por consulta ao provedor;
7. liberação da corrida e da alteração de rota;
8. crédito único na carteira;
9. estorno opcional da corrida;
10. estorno total ou parcial da regularização e reversão do crédito da carteira;
11. relatório final sem divergências críticas, incluindo estorno sem lançamento.

O relatório é gravado em:

```text
artifacts/validation/FINANCIAL_FLOW_10_46_6_*.json
```

## Depois da publicação

1. Reative a fila do webhook no painel Asaas, caso ainda esteja interrompida.
2. Abra **Painel Admin → Financeiro** e clique em **Reconciliar agora**.
3. Publique novamente o painel na Vercel.
4. Gere nova build do app Motorista para incluir a idempotência local da carteira.
5. Gere nova build do app Cliente para manter os textos e serviços alinhados à versão 10.46.6.

## Validações realizadas nesta entrega

- 121 verificações estruturais e de cenários aprovadas;
- 14 arquivos TypeScript/TSX transpilados sem erro sintático;
- imports locais das Edge Functions validados;
- modelo de regressão de status validado;
- fluxo de estorno validado quanto à ordem transacional e idempotência;
- pacote simplificado aplicado sobre a versão 10.46.5 e comparado por SHA-256;
- 35 arquivos incluídos no pacote simplificado;
- integridade dos três ZIPs validada.

A homologação financeira real depende das credenciais e dos registros Sandbox do
seu projeto. O script de homologação foi incluído para executar essa prova no
ambiente correto e gerar evidência em JSON.

## Rollback

Em caso de rollback visual, reverta os arquivos do painel e dos aplicativos. A
migration 045 adiciona colunas e índices compatíveis e não precisa ser removida.
As Edge Functions anteriores podem ser republicadas, mas os novos campos devem
permanecer para preservar eventos e diagnósticos já armazenados.
