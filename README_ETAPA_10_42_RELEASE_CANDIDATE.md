# RiderX — Etapa 10.42 Release Candidate RC1.1

## Objetivo

Transformar o Hotfix 10.41 em uma base reproduzível de release **sem alterar os fluxos funcionais existentes**. Esta etapa modifica apenas versionamento, toolchain, configuração Android, scripts de validação/build, CI e documentação.

## O que foi aplicado

- Flutter fixado em `3.38.6` e Dart `3.10.7` por `.fvmrc` e manifesto de toolchain.
- Node `22.16.0`, npm `10.9.2` e Java `21` fixados.
- Gradle `8.13` com checksum da distribuição e atualização obrigatória do Wrapper JAR, AGP `8.13.2`, Kotlin `2.3.10`, SDK Android 36 e NDK `28.2.13676358` alinhados nos dois apps.
- Cliente `1.0.42+46`, Motorista `1.0.42+58` e Admin `1.0.4`.
- Preflight de `.env` que rejeita secrets privados no front-end.
- Quality Gate local para análise, testes e build do Admin.
- Workflow de Pull Request e workflow manual de Release Candidate.
- Baseline SHA-256 do código funcional da Etapa 10.41.
- Build release bloqueado quando faltam lockfiles, credenciais públicas, token Mapbox Downloads ou assinatura Android.

## Estado dos lockfiles

Os lockfiles **não foram inventados** neste pacote. O ambiente usado para preparar a entrega não possui Flutter e o registry npm disponível não contém as dependências do painel. Gere-os em uma máquina com acesso normal aos registries oficiais:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\generate_lockfiles_10_42.ps1
```

A correção RC1.1 detecta Java 21, normaliza o `gradlew.bat` e, antes dos lockfiles, substitui o Wrapper Gradle 2.10 legado pelo Wrapper oficial 8.13 e valida seu SHA-256.

O script cria e valida:

- `apps/client_app/pubspec.lock`
- `apps/driver_app/pubspec.lock`
- `apps/admin_panel/package-lock.json`
- `artifacts/release_candidate/LOCKFILES_MANIFEST.json`

O workflow de release recusa publicar sem esses quatro arquivos válidos.

## Validação local completa

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_release_candidate_10_42.ps1 `
  -StrictLockfiles
```

## Build de produção

Antes do build, configure os três `.env`, `MAPBOX_DOWNLOADS_TOKEN` e os arquivos `android/key.properties` dos dois apps. Depois:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\build_release_candidate_10_42.ps1 `
  -AndroidArtifact both
```

Saída: `release-output/10.42-RC1.1` com `SHA256SUMS.txt`.

## Garantia de escopo

O arquivo `artifacts/release_candidate/STAGE_10_42_FUNCTIONAL_BASELINE.sha256` cobre Flutter `lib/test`, painel `src`, Supabase migrations/functions/seed e package compartilhado. O validador com `--enforce-functional-baseline` falha caso qualquer arquivo funcional tenha sido alterado nesta etapa.

## Segredos do GitHub Actions

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `MAPBOX_ACCESS_TOKEN` (`pk.*`)
- `MAPBOX_DOWNLOADS_TOKEN` (`sk.*`, apenas no CI)
- `RIDERX_CLIENT_KEYSTORE_BASE64`
- `RIDERX_CLIENT_KEY_PROPERTIES`
- `RIDERX_DRIVER_KEYSTORE_BASE64`
- `RIDERX_DRIVER_KEY_PROPERTIES`

Nunca coloque service role, Stripe secret ou token Mapbox Downloads nos apps.


## Correção RC1.1

Consulte `README_HOTFIX_10_42_RC1_1.md` para o tratamento de execução parcial, Java 21 e Wrapper no Windows.
