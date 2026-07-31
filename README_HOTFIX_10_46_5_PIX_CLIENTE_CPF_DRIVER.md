# Rider X — Hotfix 10.46.5

## Pix do Cliente e CPF/CNPJ da Carteira do Motorista

Este hotfix corrige exatamente os dois erros mostrados nas telas:

### App Cliente

```text
null value in column "external_reference" of relation "payment_transactions"
violates not-null constraint [backend 10.46.4]
```

A tabela possui o campo legado `external_reference` como obrigatório. O gateway Asaas preenchia apenas `provider_external_reference`. Agora a Edge Function grava os dois campos e o banco possui um trigger de proteção para impedir novas transações sem referência.

### App Motorista

```text
duplicate key value violates unique constraint "uq_profiles_tax_document"
```

O índice antigo tratava CPF/CNPJ como único em toda a tabela de perfis. Isso impedia a mesma pessoa de possuir uma conta Cliente e outra Motorista. Agora o documento é único dentro de cada papel:

- um CPF/CNPJ pode existir uma vez como `client`;
- o mesmo CPF/CNPJ pode existir uma vez como `driver`;
- continua proibida a duplicação entre duas contas Cliente ou duas contas Motorista.

## Proteções adicionais

- A carteira não é mais bloqueada pelo índice antigo enquanto a migration é aplicada.
- O documento válido de `drivers.document_number` continua sendo usado para gerar a cobrança.
- O cliente Asaas não é reutilizado quando já está vinculado a outro usuário RiderX.
- Quando Cliente e Motorista usam o mesmo CPF/CNPJ em contas distintas, cada conta recebe seu próprio cliente Asaas e `externalReference`.
- O backend financeiro passa a identificar a versão `10.46.5`.

## Aplicação recomendada

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_5.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

O script solicitará:

```text
ASAAS_API_KEY
ASAAS_WEBHOOK_TOKEN
```

Ele irá:

1. validar a estrutura local;
2. aplicar a migration `044`;
3. publicar as Edge Functions financeiras;
4. publicar `asaas_webhook` sem verificação JWT;
5. testar a API Key e o token do webhook;
6. confirmar o backend `10.46.5`.

## Teste depois do deploy

### Cliente

1. Feche e abra a tela de pagamento.
2. Toque em **Gerar PIX**.
3. O QR Code deve ser exibido.
4. A transação deve conter `external_reference` e `provider_external_reference`.

### Motorista

1. Feche e reabra **Carteira da plataforma**.
2. O aviso de duplicidade deve desaparecer.
3. Toque em **Pagar com Pix**.
4. A cobrança deve usar o CPF/CNPJ salvo no cadastro do motorista.

Não é necessário gerar um novo APK para essas duas correções, pois elas estão na migration e nas Edge Functions.

## Webhook

Se o Asaas ainda mostrar a fila como **Interrompida**, reative-a somente depois de o script confirmar:

```text
Webhook Asaas respondeu HTTP 200 com token válido e backend 10.46.5.
```
