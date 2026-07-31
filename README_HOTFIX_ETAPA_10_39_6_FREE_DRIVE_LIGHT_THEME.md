# Rider X — Hotfix 10.39.6

## Escopo

Este hotfix altera somente o app Motorista.

### 1. Free Drive ao expandir o mapa inicial

O botão de expandir do card de mapa na página inicial abre diretamente a Activity nativa do Mapbox em modo Free Drive, sem rota.

- Android com bridge nativa disponível: abre o Free Drive imediatamente.
- Plataforma sem suporte nativo: mantém a tela Flutter expandida como fallback.
- O Free Drive continua permitindo NAV/TOP e 2D/3D.

### 2. Tema claro nativo corrigido

As superfícies da navegação deixam de depender apenas do night mode do aparelho.

- Cards, controles, dica de rota e status recebem a paleta enviada pelo Flutter.
- Tema claro: superfícies brancas, bordas suaves e texto escuro.
- Tema escuro: superfícies grafite e texto branco.
- `forceDarkAllowed=false` impede escurecimento automático pelo Android.
- A dica e o status deixaram de usar fundo escuro hardcoded.

## Arquivos funcionais alterados

- `apps/driver_app/lib/views/home/driver_home_page.dart`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/android/app/src/main/res/drawable/riderx_nav_status.xml`
- `apps/driver_app/android/app/src/main/res/layout/activity_riderx_navigation.xml`
- `apps/driver_app/android/app/src/main/res/layout-land/activity_riderx_navigation.xml`
- `apps/driver_app/android/app/src/main/res/values/colors.xml`
- `apps/driver_app/android/app/src/main/res/values-night/colors.xml`
- `apps/driver_app/android/app/src/main/res/values/styles.xml`
- `apps/driver_app/android/app/src/main/res/values-night/styles.xml`

## Aplicação

Extraia o patch diretamente na pasta raiz `rxbox`, onde já existem `apps`, `supabase` e `scripts`.

Depois execute:

```powershell
cd C:\Users\mauri\OneDrive\Documents\rxbox\apps\driver_app
flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force .\build -ErrorAction SilentlyContinue
flutter pub get
flutter run
```

Para conferir que o patch foi realmente aplicado:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_hotfix_10_39_6.ps1
```
