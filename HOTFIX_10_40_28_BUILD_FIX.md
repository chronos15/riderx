# RiderX Hotfix 10.40.28 — Android build fix

## Alterações

1. `apps/driver_app/android/app/build.gradle.kts`
   - `ndkVersion` atualizado de `27.0.12077973` para `28.2.13676358`.

2. `RiderXEmbeddedFreeDriveMap.kt`
   - removida dependência direta de `BuildConfig.DEBUG`;
   - debug detectado por `ApplicationInfo.FLAG_DEBUGGABLE`.

## Aplicação

Extraia o ZIP completo sobre o projeto ou aplique o patch mantendo a estrutura de pastas.

Depois execute:

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

Caso o NDK 28.2 ainda não esteja instalado, abra Android Studio > SDK Manager > SDK Tools > NDK (Side by side) e instale `28.2.13676358`.
