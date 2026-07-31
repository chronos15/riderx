# RiderX — Hotfix 10.40.3

## Correção do `build.gradle.kts`

O Hotfix 10.40.2 adicionou chamadas como:

```kotlin
java.exclude("com/example/uber_driver_app/**")
```

Nesse projeto, `java` é um `AndroidSourceDirectorySet` e não expõe esse `exclude` da forma utilizada. O Kotlin DSL tentou resolver a extensão `Configuration.exclude`, mas o receiver era incompatível, interrompendo a configuração do Gradle antes da compilação.

O Hotfix 10.40.3:

- remove completamente o bloco `sourceSets/java.exclude` inválido;
- remove as três pastas Kotlin legadas durante a configuração do módulo;
- mantém apenas `com/insiders/riderxdriver/MainActivity.kt`;
- funciona também com `fvm flutter run` executado diretamente, sem depender do script;
- mantém a notificação de chamada implementada no Hotfix 10.40.2.

## Versão

```text
Motorista: 1.0.19+35
```

## Executar

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_3_gradle_fix.ps1 `
  -Action run
```

Ou diretamente no app:

```powershell
cd .\apps\driver_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

A configuração do Gradle apaga automaticamente estas pastas, caso ainda existam por causa de extrações anteriores:

```text
android/app/src/main/kotlin/com/example/uber_driver_app/
android/app/src/main/kotlin/io/ridex/uber_driver_app/
android/app/src/main/kotlin/com/insiders/ridexdriver/
```

## Publicação Supabase

Não há alteração de banco nem Edge Function. Não é necessário executar `db push` ou novo deploy das funções.
