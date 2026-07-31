# Rider X — Hotfix 10.39.7

Esta versão foi criada comparando diretamente o projeto 10.39.6 entregue na raiz. Ela não repete apenas a documentação: os arquivos funcionais listados abaixo realmente foram alterados.

## 1. Crash ao expandir o mapa do Motorista

O botão de expansão deixou de abrir a Activity completa de rota sem destino. O Free Drive agora usa `RiderXFreeDriveActivity`, uma Activity nativa separada que inicializa somente:

- MapView;
- NavigationLocationProvider;
- NavigationCamera;
- GPS/map matching;
- limite de velocidade;
- NAV/TOP, 2D/3D e recentralização manual.

Ela não cria route line, manobras, voz ou observadores de rota. A inicialização global do Navigation SDK também é protegida por `MapboxNavigationApp.isSetup()`, evitando configurar o singleton novamente ao alternar entre Free Drive e navegação de corrida.

## 2. Tema claro realmente claro

Os antigos botões nativos do Mapbox foram substituídos por controles Android próprios. A Activity aplica um tema claro ou escuro explícito antes da inflação do layout e limpa o `backgroundTint` que AppCompat/MIUI poderia reaplicar.

No tema claro, os cards e botões de NAV/TOP, 2D/3D, som, visão geral, recentralização e limite de velocidade usam superfície branca e ícones/textos escuros.

## 3. Polyline sem redesenho por GPS

A route line não recebe atualização visual no `RouteProgressObserver`. Esse observer atualiza somente câmera, manobra e progresso da viagem. A linha é redesenhada apenas pelo `RoutesObserver` quando a geometria efetivamente muda.

As renderizações são serializadas, atualizações repetidas são ignoradas e a linha anterior permanece no mapa enquanto uma nova rota é preparada.

## 4. Pino de origem/destino do Cliente

A confirmação pelo mapa não fica mais bloqueada esperando geocodificação ou cálculo remoto:

1. as coordenadas são confirmadas imediatamente;
2. a tela do pino fecha no mesmo frame;
3. uma rota local aparece imediatamente quando os dois pontos existem;
4. endereço e rota Mapbox são refinados depois;
5. falha de rede não desfaz o ponto escolhido.

O pino também foi reposicionado para coincidir com o centro útil da câmera, considerando o bottom sheet.

## Arquivos funcionais alterados

- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt` (novo)
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/example/uber_driver_app/MainActivity.kt`
- `apps/driver_app/android/app/src/main/AndroidManifest.xml`
- layouts retrato/paisagem da navegação e do Free Drive
- temas e ícones Android nativos
- `apps/driver_app/lib/views/home/driver_home_page.dart`
- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/client_app/lib/controllers/map_controller.dart`
- `apps/client_app/lib/views/home/client_home_page.dart`
- `apps/client_app/lib/widgets/mapbox_app_map_view.dart`

## Verificação

Depois de extrair o patch na raiz do repositório, execute:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_hotfix_10_39_7.ps1
```

O script valida marcadores, arquivos e hashes dos principais componentes.

## Build local

```powershell
cd apps\driver_app
flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force .\build -ErrorAction SilentlyContinue
flutter pub get
flutter run
```

Para o Cliente:

```powershell
cd ..\client_app
flutter clean
flutter pub get
flutter run
```
