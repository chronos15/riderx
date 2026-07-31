# Hotfix 10.39.1 — Repositório Maven do Flutter

## Erro corrigido

O build Android falhava ao resolver:

- `io.flutter:flutter_embedding_debug`
- `io.flutter:arm64_v8a_debug`

O `settings.gradle.kts` usava `RepositoriesMode.PREFER_SETTINGS`, portanto os
repositórios adicionados pelo plugin Flutter e pelo bloco `allprojects` eram
ignorados. O repositório Maven oficial dos artefatos Flutter não estava presente
na lista centralizada.

## Ajuste aplicado

Foi incluído em `dependencyResolutionManagement.repositories`:

```kotlin
maven {
    url = uri("https://storage.googleapis.com/download.flutter.io")
}
```

Também foi removido o bloco redundante `allprojects.repositories` do
`android/build.gradle.kts`, eliminando a configuração que o Gradle informava
estar ignorando.

## Escopo

Somente estes arquivos foram alterados:

- `apps/driver_app/android/settings.gradle.kts`
- `apps/driver_app/android/build.gradle.kts`

A Activity de navegação, código Flutter, Cliente, Admin e Supabase não foram
alterados.

## Executar

```powershell
cd apps\driver_app
flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
flutter pub get
flutter run
```

O token `MAPBOX_DOWNLOADS_TOKEN=sk.*` com `Downloads:Read` continua necessário
no arquivo global `%USERPROFILE%\.gradle\gradle.properties`.
