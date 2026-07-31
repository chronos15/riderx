# Rider X — Hotfix 10.6

Este hotfix corrige os erros de autorização/e-mail do Mercado Pago e libera a
troca segura da forma de pagamento enquanto a solicitação ainda está em
`awaiting_payment`.

## Correções

- Remove o e-mail fixo `cliente@riderx.app` do formulário do cartão.
- Usa o e-mail real da conta autenticada.
- Rejeita e-mails técnicos (`.local`, `.invalid`, `.test`) antes de chamar o
  gateway.
- Valida se Access Token, Public Key e `MERCADO_PAGO_ENVIRONMENT` pertencem ao
  mesmo ambiente.
- Traduz `Unauthorized use of live credentials` e `Access denied` para uma
  orientação de configuração.
- Usa o domínio HTTPS real do projeto Supabase como origem do formulário, em
  vez de simular o domínio `riderx.app`.
- Permite trocar entre PIX/cartão online e as combinações físicas aceitas.
- Cancela a tentativa anterior no Mercado Pago antes de liberar a nova opção.
- Impede a troca se o pagamento for aprovado durante o processo.
- Impede a troca depois do matching com um motorista.
- Registra a alteração no histórico de auditoria.

## Produto correto no Mercado Pago

A aplicação deve usar **Checkout Transparente**, não Checkout Pro, Checkout
Bricks ou Assinaturas.

Em produção, copie da mesma aplicação:

- Access Token de produção (`APP_USR-...`);
- Public Key de produção (`APP_USR-...`);
- assinatura secreta do webhook de produção.

## Configuração

```powershell
npx supabase secrets set MERCADO_PAGO_ACCESS_TOKEN="APP_USR-SEU_ACCESS_TOKEN"
npx supabase secrets set MERCADO_PAGO_PUBLIC_KEY="APP_USR-SUA_PUBLIC_KEY"
npx supabase secrets set MERCADO_PAGO_WEBHOOK_SECRET="SUA_ASSINATURA"
npx supabase secrets set MERCADO_PAGO_ENVIRONMENT="production"
```

Não misture chaves `TEST-...` com `APP_USR-...`.

O e-mail usado no cadastro do Cliente precisa ser real e possuir domínio
válido. Se a conta atual usa um endereço técnico, atualize o perfil antes de
tentar pagar.

## Publicação

Na raiz do projeto:

```powershell
npx supabase db push
npx supabase functions deploy create_payment_checkout
```

O `db push` precisa aplicar:

```text
026_stage10_6_secure_payment_switch.sql
```

Depois atualize o Cliente:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

## Teste

1. Crie uma corrida com PIX online.
2. Gere o PIX e, sem pagá-lo, toque em **Alterar forma de pagamento**.
3. Selecione cartão online.
4. Confirme que o QR Code anterior foi cancelado.
5. Preencha o cartão e confirme que não aparece `Access denied`.
6. Repita trocando para pagamento físico.
7. Confirme que a busca começa e somente motoristas compatíveis recebem a
   oferta.
8. Confirme que não é possível trocar depois do aceite do motorista.
9. Confirme que um pagamento aprovado nunca pode ser trocado.

Versão do Cliente: `1.0.6+21`.
