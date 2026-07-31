# Hotfix Etapa 9.1 — Cancelamento, compartilhamento e embarque

## Ajustes

- O botão **Confirmar cancelamento** agora ocupa a largura total e não estoura
  em telas estreitas.
- O token de compartilhamento não depende mais de `gen_random_bytes`, que pode
  ficar fora do `search_path` no Supabase.
- A entrada do código de embarque foi movida para um bottom sheet com foco
  controlado, teclado numérico e validação de exatamente quatro dígitos.

## Aplicar no Supabase

Para um banco que já recebeu as migrations anteriores, execute no SQL Editor:

```text
sql/hotfix_etapa_9_1_share_token.sql
```

Se o projeto é publicado pela CLI e mantém histórico de migrations:

```powershell
supabase db push
```

## Atualizar os apps

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```
