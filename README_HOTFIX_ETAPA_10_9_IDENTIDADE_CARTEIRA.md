# Rider X — Hotfix 10.9: identidade correta da carteira Mercado Pago

Este hotfix corrige o ciclo em que o app continuava exibindo:

```text
O Mercado Pago recusou o e-mail de homologação...
Publique o Hotfix 10.8 e tente novamente.
```

mesmo depois da publicação do Hotfix 10.8.

## Causa confirmada no código da Etapa 10.8

O Hotfix 10.8 separou corretamente os e-mails no backend, mas deixou três
pontos que ainda permitiam reutilizar a identidade errada:

1. `wallet_config` devolvia `test@testuser.com` ao formulário usado para
   **tokenizar um cartão que seria salvo**. Para carteira, o token precisa ser
   gerado com o mesmo `test_payer_<n>@testuser.com` do cliente salvo.
2. O vínculo local em `payment_provider_customers` era aceito sem consultar o
   cliente no Mercado Pago e sem validar o e-mail realmente gravado nele.
3. A criação do cliente continuava usando a mesma chave de idempotência da
   Etapa 10.7 (`customer-<user_id>`). Uma tentativa anterior podia ser
   reaproveitada pelo provedor, devolvendo novamente o cliente criado com a
   identidade incompatível.

## Correções

- A carteira passa a tokenizar novos cartões com
  `test_payer_<n>@testuser.com` no sandbox.
- Pagamentos com cartão novo e PIX continuam usando `test@testuser.com`.
- Antes de reutilizar um cliente salvo localmente, a função consulta o Mercado
  Pago e confirma que o e-mail corresponde à identidade esperada.
- A busca por cliente por e-mail também é executada no sandbox, recuperando um
  cliente válido já criado quando o vínculo local não chegou a ser persistido.
- A chave de idempotência da criação de cliente agora inclui ambiente e
  identidade, impedindo o reaproveitamento da criação incompatível do 10.7.
- Os retornos de configuração informam `backend_version: 10.9`.
- Erros do gateway terminam com `[backend 10.9]` e registram código/status nos
  logs da Edge Function sem registrar número do cartão, CVV ou token.
- A mensagem não manda mais republicar o 10.8 indefinidamente.

## Arquivos alterados

```text
supabase/functions/create_payment_checkout/index.ts
supabase/functions/_shared/mercado_pago.ts
```

Arquivo adicional:

```text
scripts/deploy_hotfix_10_9.ps1
```

## Publicação

Na raiz do projeto, execute:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy_hotfix_10_9.ps1
```

Ou publique manualmente no projeto já vinculado:

```powershell
npx supabase link --project-ref cfrhwerykoipspvuxsvh
npx supabase functions deploy create_payment_checkout --project-ref cfrhwerykoipspvuxsvh
```

### Não executar

Este hotfix não altera banco nem Flutter. Portanto, não execute:

```text
npx supabase db push
flutter clean
flutter pub get
gerar APK novamente
```

Os secrets atuais permanecem. Não sobrescreva Access Token/Public Key se as
credenciais de teste já pertencem à mesma aplicação Checkout Transparente.

## Teste obrigatório

1. Feche completamente o app Cliente e abra novamente.
2. Abra **Carteira**.
3. Cadastre um cartão de teste do Mercado Pago.
4. Crie uma corrida com cartão online pré-pago.
5. Teste **Usar outro cartão**.
6. Teste novamente selecionando o cartão salvo e informando o CVV.
7. Teste um PIX para confirmar que pagamentos novos continuam funcionando.

Cartões exclusivamente de homologação criados durante os Hotfixes 10.7/10.8
podem precisar ser cadastrados novamente. Nenhum cartão de produção é alterado.

## Como confirmar que a função certa foi publicada

Se ocorrer um novo erro, a mensagem deverá terminar com:

```text
[backend 10.9]
```

Nos logs da Edge Function `create_payment_checkout`, também aparecerá:

```text
[RiderX Payments 10.9]
```

Se a mensagem antiga continuar aparecendo sem `[backend 10.9]`, o deploy foi
feito em outro projeto Supabase, em outra pasta, ou a função remota não recebeu
este patch.
