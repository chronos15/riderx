# Mapbox Navigation SDK nativo — Android

## Hotfix 10.39

A navegação do app Motorista passa a usar uma `Activity` Android isolada com o
Mapbox Navigation SDK nativo. O Flutter continua responsável por autenticação,
Supabase, corrida, pagamentos e demais telas.

## O que é nativo

- GPS e sessão de viagem do Navigation SDK;
- localização aprimorada e aderida à via (`enhancedLocation` / map matching);
- seta oficial de navegação orientada pelo bearing nativo;
- `NavigationCamera` para acompanhamento fluido;
- reroute automático quando o motorista sai do trajeto;
- banner de manobra, voz em português e progresso da viagem;
- rota principal e alternativas com etiquetas clicáveis;
- modo NAV ou Top View;
- modo 2D ou 3D;
- estilos Mapbox diurno e noturno conforme o tema do Flutter.

## Segurança e token de build

O token público `pk.*` continua no recurso Android e é usado em runtime. Para o
Gradle baixar as dependências do SDK nativo, a Mapbox exige outro token, secreto,
com prefixo `sk.*` e escopo `Downloads:Read`.

Nunca salve esse token secreto em `.env`, no código, no Git ou dentro do APK.
Configure-o no arquivo global do Gradle:

```text
%USERPROFILE%\.gradle\gradle.properties
MAPBOX_DOWNLOADS_TOKEN=sk.seu_token
SDK_REGISTRY_TOKEN=sk.seu_token
```

Ou execute na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\configure_mapbox_native_android.ps1 `
  -DownloadsToken "sk.SEUTOKEN"
```

## Executar

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

## Como abrir

Durante uma corrida, toque em **Navegar** e escolha **Mapbox Navigation nativo**.
O Waze e a navegação Flutter anterior permanecem disponíveis somente como
fallback, sem alteração nos estados da corrida.

## Arquitetura

```text
Flutter
  NativeMapboxNavigationService
    MethodChannel: riderx/mapbox_native_navigation
      MainActivity.kt
        RiderXNavigationActivity.kt
          MapboxNavigation
          NavigationLocationProvider
          NavigationCamera
          RoutesObserver
          RouteProgressObserver
          VoiceInstructionsObserver
```

## iOS

O iOS não foi alterado neste hotfix. A próxima integração pode reutilizar o
mesmo contrato Flutter e apresentar o controlador nativo do Mapbox Navigation
para iOS.
