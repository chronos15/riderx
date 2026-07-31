# Hotfix 10.27 — Login do motorista / Supabase

## Causa
O arquivo `apps/driver_app/.env` estava com `SUPABASE_URL` e `SUPABASE_ANON_KEY` vazios. Com a URL vazia, o Supabase Auth montava o endpoint relativo `/auth/v1`, gerando `AuthRetryableFetchException: Invalid argument(s): No host specified in URI /auth/v1`.

## Ajustes
- Validação obrigatória da URL e da anon key antes de inicializar o Supabase.
- Suporte a `.env` e também a `--dart-define`.
- Remoção do FVM do script novo.
- Remoção de `.fvmrc` e `android/local.properties` da entrega.
- O patch não inclui `.env`, evitando sobrescrever credenciais locais.

## Configuração necessária
Edite `apps/driver_app/.env`:

```env
SUPABASE_URL=https://cfrhwerykoipspvuxsvh.supabase.co
SUPABASE_ANON_KEY=SUA_ANON_KEY_DO_SUPABASE
```

A anon key pode ser copiada em Supabase Dashboard > Project Settings > API.

## Executar

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_hotfix_10_27_driver_auth.ps1 -Action run
```
