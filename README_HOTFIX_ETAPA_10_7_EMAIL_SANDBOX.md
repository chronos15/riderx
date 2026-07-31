# Rider X — Hotfix 10.7

Corrige o erro `invalid domain user email` no ambiente de homologação do
Checkout Transparente do Mercado Pago.

## Causa

A Etapa 10.6 gerava endereços como:

```text
test_payer_123456@testuser.com
```

No sandbox, o Mercado Pago aceita somente:

```text
test@testuser.com
```

Por isso, o e-mail real configurado no app não era o problema: em homologação,
ele nem sequer era enviado ao gateway.

## Correções

- Homologação usa obrigatoriamente `test@testuser.com`.
- Produção continua usando o e-mail real e validado da conta autenticada.
- O formulário seguro de cartão recebe o mesmo e-mail correto do backend.
- Clientes de teste do provedor ficam isolados por usuário do Rider X, evitando
  compartilhar cartões entre contas porque todos usam o mesmo e-mail no
  sandbox.
- O vínculo de cliente do provedor passa a ser separado entre `sandbox` e
  `production`.
- O erro de e-mail inválido do sandbox ganha mensagem amigável.

## Publicação

Extraia o ZIP sobre a Etapa 10.6 e publique somente a função:

```powershell
npx supabase functions deploy create_payment_checkout
```

Não é necessário executar `db push`, alterar secrets, limpar o Flutter ou gerar
um novo APK para este hotfix.

Mantenha as credenciais de homologação no mesmo ambiente:

```powershell
npx supabase secrets set MERCADO_PAGO_ACCESS_TOKEN="TEST-SEU_ACCESS_TOKEN"
npx supabase secrets set MERCADO_PAGO_PUBLIC_KEY="TEST-SUA_PUBLIC_KEY"
npx supabase secrets set MERCADO_PAGO_ENVIRONMENT="sandbox"
```

Não use cartão real em homologação. Use os cartões e dados de titular de teste
fornecidos pelo Mercado Pago.
