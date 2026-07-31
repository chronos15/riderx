# Rider X — Hotfix Etapa 10.3

Corrige corridas criadas em versões anteriores que ficavam presas em
`FunctionException (409): esta corrida já utiliza pagamento online pré-pago`.

## Correções

- Reutiliza checkout pendente ainda válido.
- Não cria nova cobrança quando já existe transação aprovada.
- Reconcilia corrida/solicitação quando o banco já possui pagamento aprovado.
- Permite pagar uma corrida legada pré-paga que terminou com status pendente.
- Localiza transações tanto por `ride_id` quanto por `ride_request_id`.
- Permite sair da pendência e solicitar uma nova corrida sem apagar ou baixar o financeiro.
- Mantém a pendência acessível pelo histórico.

## Publicação

```powershell
npx supabase db push
npx supabase functions deploy create_payment_checkout
```

Opcionalmente, valide a instalação no SQL Editor com:

```text
sql/verificar_hotfix_etapa_10_3.sql
```

Atualize o Cliente:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

Versão do Cliente: `1.0.3+18`.
