# Relatório de validação — Mapbox Native Android Hotfix 10.39.1

## Falha corrigida

O Gradle não conseguia resolver os artefatos do Flutter:

- `io.flutter:flutter_embedding_debug`
- `io.flutter:arm64_v8a_debug`

A causa era `RepositoriesMode.PREFER_SETTINGS` no app Motorista. Esse modo
prioriza os repositórios de `settings.gradle.kts` e ignora os repositórios de
projeto. O Maven do Flutter não havia sido declarado na lista centralizada.

## Alterações

1. Adicionado o Maven oficial dos artefatos Flutter em
   `dependencyResolutionManagement.repositories`:

   ```kotlin
   maven {
       url = uri("https://storage.googleapis.com/download.flutter.io")
   }
   ```

2. Removido o bloco redundante `allprojects.repositories` de
   `android/build.gradle.kts`, pois ele era ignorado pelo modo
   `PREFER_SETTINGS` e gerava o aviso exibido no build.

## Escopo preservado

Não houve alteração em:

- Activity nativa Mapbox;
- bridge Flutter ↔ Android;
- dependências Mapbox Navigation;
- código Dart;
- app Cliente;
- painel Admin;
- Supabase e Edge Functions.

## Validações realizadas

- sintaxe estrutural dos dois arquivos Kotlin DSL revisada;
- repositórios `google()`, `mavenCentral()`, Flutter e Mapbox presentes na
  resolução centralizada;
- autenticação Mapbox preservada por `MAPBOX_DOWNLOADS_TOKEN`/`SDK_REGISTRY_TOKEN`;
- ausência de token secreto real `sk.*` na entrega;
- comparação com o Hotfix 10.39 confirmou que somente os dois arquivos Gradle e
  a documentação deste hotfix foram alterados/adicionados;
- patch ZIP reconstruído sobre uma cópia limpa e comparado com o projeto final.

## Limitação

Não foi possível executar o build Android neste ambiente porque não há Flutter
SDK/Android SDK nem o token secreto Mapbox de download. A correção ataca
exatamente o estágio que falhou no log: resolução de `io.flutter:*`.

## Comandos locais

```powershell
cd C:\Users\mauri\OneDrive\Documents\rxbox\apps\driver_app

flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force .\build -ErrorAction SilentlyContinue
flutter pub get
flutter run
```
