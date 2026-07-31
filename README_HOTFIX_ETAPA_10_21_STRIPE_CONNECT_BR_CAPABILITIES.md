# Rider X — Hotfix 10.21: Stripe Connect no Brasil

## Erro corrigido

```text
you cannot request the transfers capability without the card_payments capability for accounts in BR
```

## Causa

Na Etapa 10.20, a criação da conta conectada do motorista solicitava somente:

```text
capabilities[transfers][requested]=true
```

Para contas conectadas brasileiras, a Stripe exige que `card_payments` e
`transfers` sejam solicitadas juntas. Isso também se aplica quando o Rider X
usa `separate charges and transfers` e a cobrança do passageiro acontece na
conta da plataforma.

A conta do motorista não passa a cobrar diretamente o passageiro. A cobrança
continua sendo criada na conta principal do Rider X; `card_payments` é uma
capability obrigatória da conta conectada no Brasil.

## Correções

- Novas contas conectadas BR solicitam `card_payments` e `transfers` juntas.
- Contas já criadas sem uma das capabilities são reparadas automaticamente.
- A correção é idempotente e não cria uma segunda conta Stripe.
- O status `enabled` no Brasil só é exibido depois que as duas capabilities e
  os payouts estiverem ativos.
- A chave de idempotência de criação foi versionada para o Hotfix 10.21.
- O backend `stripe_connect` passa a responder como versão `10.21`.

## Publicação

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy_hotfix_10_21.ps1
```

Ou manualmente:

```powershell
npx supabase link --project-ref cfrhwerykoipspvuxsvh
npx supabase functions deploy stripe_connect --project-ref cfrhwerykoipspvuxsvh
```

Não é necessário:

```text
npx supabase db push
flutter clean
flutter pub get
gerar novo APK
```

## Teste

1. Feche e abra novamente o app Motorista.
2. Entre em `Conta → Recebimentos e conta bancária`.
3. Toque em configurar/continuar cadastro.
4. Confirme que o onboarding hospedado da Stripe abre.
5. Conclua os dados solicitados.
6. Volte ao app e confira o status da conta.
7. Nos logs da Edge Function, confirme:

```text
[RiderX Stripe Connect 10.21]
```

Contas que falharam antes de serem criadas não precisam ser excluídas. Caso uma
conta tenha sido criada parcialmente, o backend solicitará as capabilities
faltantes na próxima sincronização.
