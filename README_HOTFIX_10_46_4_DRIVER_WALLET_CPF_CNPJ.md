# Rider X — Hotfix 10.46.4

## Carteira Driver, CPF/CNPJ e cliente Asaas sincronizados

Este hotfix complementa o 10.46.3 e corrige a geração de Pix e boleto na **Carteira da plataforma** do aplicativo Motorista.

## Causa encontrada

O formulário do motorista gravava o documento apenas em:

```text
drivers.document_number
```

A função `driver_wallet`, porém, procurava somente:

```text
profiles.tax_document
```

Por isso o documento aparecia preenchido no aplicativo, mas o backend continuava entendendo que ele estava ausente.

Também havia um segundo caso: se o cliente do motorista já tivesse sido criado no Asaas sem CPF/CNPJ, o vínculo era reutilizado sem atualizar os dados cadastrais. O Asaas então recusava Pix ou boleto solicitando CPF/CNPJ.

## Correções

- Nova migration `043_hotfix_10_46_4_driver_tax_document_wallet.sql`.
- Backfill automático de documentos válidos existentes em `drivers.document_number`.
- Nova RPC transacional `update_my_driver_personal_data_rpc`.
- Nome, telefone, CPF/CNPJ e nascimento são salvos de forma consistente.
- A carteira aceita o documento de `profiles` ou, para cadastros legados, de `drivers`.
- Documento legado válido é sincronizado automaticamente no perfil.
- Cliente já existente no Asaas é atualizado por `PUT /customers/{id}` antes da cobrança.
- Pix e boleto bloqueiam antecipadamente documentos ausentes ou inválidos com mensagem clara.
- Campo do app Driver agora aceita CPF ou CNPJ, aplica máscara automática e valida os dígitos.
- Após a primeira validação, o documento fica protegido contra alteração acidental.
- Mensagens estruturadas do Supabase/Asaas não viram `[object Object]`.
- Funções financeiras e webhook identificados como backend `10.46.4`.

## Aplicação

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_4.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

O script solicita:

- `ASAAS_API_KEY`
- `ASAAS_WEBHOOK_TOKEN`

Ele aplica as migrations 041, 042 e 043, publica as funções financeiras e testa a API e o webhook.

O comando compatível também aponta para o hotfix atual:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_banco_10_46.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

## Rebuild do app Motorista

```powershell
cd .\apps\driver_app
flutter clean
flutter pub get
flutter run
```

No app:

1. Abra **Conta → Dados pessoais**.
2. Confirme o CPF ou CNPJ formatado.
3. Salve as alterações.
4. Volte para **Carteira da plataforma**.
5. Gere um Pix e um boleto de teste.

## Webhook interrompido

Depois de publicar o backend e confirmar que o teste retorna HTTP 200:

1. Abra **Asaas → Integrações → Webhooks**.
2. Abra o webhook Rider X.
3. Confirme URL e token.
4. Clique em **Reativar fila** ou **Remover penalização**.

URL:

```text
https://cfrhwerykoipspvuxsvh.supabase.co/functions/v1/asaas_webhook
```

## Validação estrutural

```powershell
python .\scripts\verify_hotfix_10_46_4.py
```

A validação live da API e do webhook é executada pelo script de aplicação usando as credenciais informadas.
