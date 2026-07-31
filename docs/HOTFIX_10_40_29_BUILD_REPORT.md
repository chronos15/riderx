# RiderX Hotfix 10.40.29 — Relatório de build

## Ambiente desta execução

- Java disponível: OpenJDK 21.0.10.
- Compilador Kotlin standalone disponível: 1.9.0.
- Flutter/Dart: não instalados no ambiente de geração.
- Acesso externo: indisponível.

## Validações concluídas

1. Scanner estrutural de delimitadores em todos os arquivos Kotlin/Dart alterados: aprovado.
2. Parser Kotlin standalone: não encontrou erros de sintaxe. As referências `android.*`, Flutter e Mapbox ficaram não resolvidas porque o comando standalone não possui o classpath Android/Gradle.
3. `ndkVersion = "28.2.13676358"`: confirmado.
4. `BuildConfig` no renderer nativo: ausente.
5. `deleteAll()` no renderer de Active Guidance: ausente.
6. Handler Flutter de `nativeNavigationTelemetry`: presente.
7. Migração Supabase e parâmetro `p_source`: presentes.

## Tentativa de build

Comando executado:

```text
apps/driver_app/android/gradlew :app:compileDebugKotlin --offline --stacktrace
```

Resultado: o wrapper tentou descarregar `https://services.gradle.org/distributions/gradle-8.13-bin.zip` e falhou com:

```text
java.net.UnknownHostException: services.gradle.org
```

A falha ocorreu antes de Gradle carregar o projeto, portanto não representa erro Kotlin do hotfix. Também não permite afirmar que a compilação completa foi aprovada.

## Build obrigatório no computador de desenvolvimento

```powershell
cd C:\Users\Dev_\Documents\fluuter_ui_2
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_29_native_navigation.ps1 `
  -Action apk `
  -DeployDatabase
```

O script executa, nesta ordem:

1. validação estrutural;
2. `flutter pub get`;
3. `flutter analyze`;
4. `:app:compileDebugKotlin`;
5. `flutter build apk --debug`;
6. `npx supabase db push`, quando `-DeployDatabase` for informado.

O APK esperado é:

```text
apps\driver_app\build\app\outputs\flutter-apk\app-debug.apk
```
