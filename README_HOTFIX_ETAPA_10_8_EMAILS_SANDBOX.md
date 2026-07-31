# Rider X — Hotfix 10.8

Corrige o erro `invalid domain user email` no ambiente de homologação do
Checkout Transparente do Mercado Pago, inclusive ao abrir ou usar cartões
salvos.

## Causa

O Hotfix 10.7 utilizava `test@testuser.com` tanto para criar pagamentos quanto
para criar o cliente da carteira. As duas APIs do Mercado Pago possuem regras
de homologação diferentes:

```text
Pagamento PIX/cartão novo: test@testuser.com
Cliente/cartão salvo:       test_payer_<1 a 10 dígitos>@testuser.com
```

Por isso, selecionar cartão ou acessar a carteira podia falhar mesmo com o
e-mail de pagamento correto.

## Correções

- Pagamentos novos em homologação usam `test@testuser.com`.
- Clientes da carteira usam `test_payer_<n>@testuser.com`.
- O endereço `test_payer` é determinístico e exclusivo por usuário do Rider X.
- Pagamentos com cartão salvo usam o mesmo cliente/e-mail da carteira.
- O cliente de teste da carteira é recriado uma vez para não reutilizar um
  cadastro incompatível criado pelo Hotfix 10.7.
- Produção continua usando o e-mail real e validado da conta autenticada.
- O vínculo de cliente do provedor passa a ser separado entre `sandbox` e
  `production`.
- A mensagem de erro identifica as duas regras de e-mail de homologação.

## Publicação

Extraia o ZIP sobre a Etapa 10.7 e publique somente a função:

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

Na primeira abertura da carteira após a publicação, cartões exclusivamente de
homologação podem precisar ser cadastrados novamente. Nenhum cartão de produção
é alterado.
