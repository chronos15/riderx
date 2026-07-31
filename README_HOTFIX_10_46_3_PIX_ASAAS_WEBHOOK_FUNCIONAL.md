# Rider X — Hotfix 10.46.3

## Pix Asaas e webhook funcional

Este hotfix corrige o fluxo completo de Pix Asaas usado pelo aplicativo Cliente, inclusive cobranças complementares de alteração de rota.

## Causas encontradas

1. O Hotfix 10.46.2 publicava somente `create_payment_checkout` e `asaas_gateway_admin`. As funções que realmente criam o Pix e recebem os eventos (`pix_payment_gateway` e `asaas_webhook`) podiam continuar na versão antiga.
2. O webhook retornava erro para eventos não utilizados ou quando uma etapa interna de conciliação falhava. Após falhas consecutivas, o Asaas interrompia a fila.
3. Um trigger legado da fase Stripe-only regravava `payment_provider = stripe`, mesmo quando a transação havia sido criada no Asaas.
4. Uma cobrança Asaas já criada sem QR salvo localmente não recuperava novamente o QR Code.
5. O app Cliente ocultava detalhes do erro devolvido pela Edge Function.
6. O estorno administrativo ainda bloqueava transações Asaas.

## Correções aplicadas

- `pix_payment_gateway` atualizado para backend `10.46.3`.
- Recuperação automática de cobrança pelo `externalReference`.
- Recuperação do QR Code com tentativas controladas.
- Reaproveitamento seguro da cobrança existente, evitando cobrança duplicada.
- Timeout e mensagens claras para falhas de conexão com o Asaas.
- Webhook com autenticação por `asaas-access-token`.
- Webhook responde rapidamente após persistir o evento.
- Eventos não utilizados são aceitos com HTTP 200 e não interrompem a fila.
- Eventos falhos ficam armazenados e são reenfileirados ao validar o Asaas no Admin.
- Migration `042` preserva `asaas` como provedor real da corrida.
- App Cliente exibe a mensagem real do Supabase/Asaas e renova a sessão em erro 401.
- Cancelamento de pré-pagamento Pix cancela a cobrança no Asaas e a solicitação no Rider X.
- Estorno administrativo aceita Stripe e Asaas.
- Script publica todas as Edge Functions dependentes do fluxo financeiro.
- Verificação final testa a API do Asaas e o endpoint do webhook.

## Aplicação recomendada

Na raiz do projeto, execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_3.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

O script solicitará:

- `ASAAS_API_KEY`
- `ASAAS_WEBHOOK_TOKEN`

Use a chave e o token da mesma conta Sandbox configurada no Asaas.

O comando legado também continua funcionando e aponta para este hotfix:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_banco_10_46.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

## O que o script executa

1. Publica os Secrets do Asaas.
2. Aplica as migrations `041` e `042`.
3. Publica:
   - `pix_payment_gateway`
   - `asaas_gateway_admin`
   - `create_payment_checkout`
   - `driver_wallet`
   - `driver_payout`
   - `finish_ride`
   - `refund_payment`
   - `asaas_webhook` com `--no-verify-jwt`
4. Valida a API Key diretamente no ambiente selecionado.
5. Testa o webhook com o token configurado.
6. Exige resposta do backend `10.46.3`.

## Webhook no Asaas

URL:

```text
https://cfrhwerykoipspvuxsvh.supabase.co/functions/v1/asaas_webhook
```

O token configurado no campo de autenticação do webhook precisa ser exatamente o mesmo valor informado como `ASAAS_WEBHOOK_TOKEN`.

Como o webhook atual aparece como **Interrompido**, depois de aplicar o hotfix:

1. Abra o Asaas pelo navegador.
2. Entre em **Integrações → Webhooks**.
3. Abra o webhook do Rider X.
4. Confirme a URL e o token.
5. Clique em **Reativar fila** ou **Remover penalização**.
6. Mantenha o webhook ativo.

Não crie um token diferente no Supabase. Os dois lados precisam usar o mesmo valor.

## Configuração no Admin Rider X

1. Publique novamente o painel Admin.
2. Abra **Pagamentos e Asaas**.
3. Clique em **Validar conexão**.
4. Confirme:
   - credencial pronta;
   - webhook HTTP 200;
   - backend `10.46.3`;
   - ambiente `sandbox`;
   - nenhum evento pendente após o reprocessamento.
5. Ative **Habilitar Asaas Pix**.
6. Selecione **Asaas Pix** em **Pix pago pelos clientes**.
7. Clique em **Publicar pagamentos**.

## App Cliente

Gere uma nova build do aplicativo Cliente, porque o tratamento de erro e o cancelamento correto do Pix também foram alterados.

```powershell
cd .\apps\client_app
flutter clean
flutter pub get
flutter run
```

## Teste final

1. Use um cliente com CPF ou CNPJ válido cadastrado.
2. Solicite uma corrida com pagamento online por Pix.
3. Confirme que o QR Code e o Pix copia e cola aparecem.
4. Pague a cobrança no Sandbox.
5. Confirme que a solicitação muda para busca de motorista.
6. Faça uma alteração de destino que gere valor adicional.
7. Confirme que a cobrança complementar cria outro Pix no mesmo provedor da tarifa original.
8. Pague e confirme que a nova rota é aplicada.
9. No Admin, execute **Validar conexão** e confirme que não restaram eventos pendentes.

## Respostas esperadas

### Token diferente do Asaas

```text
Token de webhook Asaas inválido. HTTP 401
```

### Função não publicada

```text
A função pix_payment_gateway não está publicada no Supabase.
```

### API Key ausente ou ambiente incorreto

```text
O Asaas foi selecionado, mas ASAAS_API_KEY não está configurada.
```

### Documento ausente

```text
Cadastre um CPF ou CNPJ válido em Conta → Dados pessoais antes de pagar.
```

### Operação correta

O script encerra com:

```text
[OK] Webhook Asaas respondeu HTTP 200 com token válido e backend 10.46.3.
[OK] Rider X Hotfix 10.46.3 aplicado.
```

## Validação estrutural local

```powershell
python .\scripts\verify_hotfix_10_46_3.py
```

A validação live depende das credenciais Sandbox e é realizada pelo próprio `executar_hotfix_10_46_3.ps1` durante a publicação.
