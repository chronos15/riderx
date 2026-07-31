# Rider X — Hotfix 10.39

## Navegação Mapbox nativa no Android do app Motorista

Este hotfix substitui somente a experiência de navegação ativa do motorista no
Android por uma `Activity` baseada no Mapbox Navigation SDK nativo. As telas,
controllers, Supabase, pagamentos, aceite e estados da corrida continuam no
Flutter.

## Correções principais

- GPS consumido diretamente pelo Navigation SDK;
- localização aprimorada e aderida à via (`enhancedLocation`);
- seta oficial Mapbox orientada pelo bearing do SDK;
- `NavigationCamera` nativa para acompanhamento sem saltos artificiais;
- recálculo automático quando o motorista sai da rota;
- banner de manobra, voz pt-BR, limite de velocidade e painel de ETA;
- rotas alternativas exibidas e selecionáveis por toque na linha ou no ETA;
- alternância entre NAV e Top View;
- alternância entre 2D e 3D;
- mapa diurno/noturno conforme o tema do app;
- posição Flutter usada somente como fallback inicial após 5 segundos, caso o
  SDK ainda não tenha entregue uma localização aprimorada.

## O que não foi alterado

- app Cliente;
- painel Admin;
- banco, Edge Functions e Supabase;
- fluxo de chamada, aceite, início e finalização da corrida;
- pagamentos;
- iOS, que continua temporariamente com a navegação Flutter anterior.

## Configuração obrigatória do token de download

O token público `pk.*` já está configurado para uso em runtime. O build do SDK
nativo requer também um token secreto Mapbox `sk.*` com `Downloads:Read`. Esse
token não deve ficar no projeto.

Na raiz do projeto, execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\configure_mapbox_native_android.ps1 `
  -DownloadsToken "sk.SEUTOKEN"
```

O script grava `MAPBOX_DOWNLOADS_TOKEN` e `SDK_REGISTRY_TOKEN` apenas em:

```text
%USERPROFILE%\.gradle\gradle.properties
```

## Build

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

## Uso

Com uma corrida aceita ou em andamento:

1. toque em **Navegar**;
2. escolha **Mapbox Navigation nativo**;
3. use **NAV/TOP** para alternar o acompanhamento;
4. use **2D/3D** para alternar a inclinação;
5. toque na linha ou na etiqueta de uma rota alternativa para torná-la
   principal;
6. use o botão de fechar para voltar à corrida no Flutter.

## Arquivos técnicos

- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXRouteCalloutAdapter.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/example/uber_driver_app/MainActivity.kt`
- `apps/driver_app/lib/services/native_mapbox_navigation_service.dart`
- `apps/driver_app/android/app/src/main/res/layout/activity_riderx_navigation.xml`
- `docs/MAPBOX_NATIVE_NAVIGATION_ANDROID.md`
