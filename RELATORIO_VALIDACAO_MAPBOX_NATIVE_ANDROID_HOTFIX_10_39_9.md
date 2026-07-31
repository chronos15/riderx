# Relatório de validação — Mapbox Native Android Hotfix 10.39.9

## Resultado da auditoria

O Hotfix 10.39.8 continha os valores visuais solicitados dentro de `RiderXNavigationActivity.kt`, mas a presença desses valores não garantia que a Activity fosse executada no fluxo real.

A auditoria encontrou quatro causas funcionais:

1. **Restauração incompleta da corrida ativa** — `loadActiveRide()` restaurava os dados e iniciava o polling, mas não preenchia `_pendingAutomaticNavigationRideId`. Após reabrir o app, a tela continuava no mapa Flutter antigo.
2. **Corrida entre rota e estilo** — `RoutesObserver` podia disparar antes de `routeLineView.initializeLayers(style)`. A renderização então não tinha estilo válido e podia perder o primeiro desenho personalizado.
3. **Desacoplamento de câmera incompleto** — o gesto marcava `cameraDetachedByGesture`, mas não colocava a `NavigationCamera` em `IDLE`. Uma transição em curso ainda podia puxar o mapa de volta, e o observer de estado podia ocultar o botão.
4. **Dica temporária cancelada prematuramente** — `RoutesObserver` ocultava a dica em qualquer atualização, anulando o temporizador de cinco segundos.

Também foi corrigida a associação da camada 3D ao estilo atual, evitando que uma recriação de estilo reutilizasse a referência da camada anterior.

## Caminho de execução validado

```text
DriverController.loadActiveRide
  -> pendingAutomaticNavigationRideId
  -> DriverOperationPage._maybeOpenAutomaticNavigation
  -> NativeMapboxNavigationService.startNavigation
  -> MethodChannel riderx/mapbox_native_navigation
  -> MainActivity.startNativeNavigation
  -> RiderXNavigationActivity
```

O `AndroidManifest.xml` registra `RiderXNavigationActivity` e `MainActivity` envia a corrida ativa para essa classe, não para a Activity separada de Free Drive.

## Comportamentos preservados do 10.39.8

- puck oficial Mapbox com escala `6.0–8.7` na corrida ativa;
- zoom `19.45/19.65`;
- pitch `60°` em NAV/3D;
- polyline principal até `82`, com casing até `96`;
- alternativas cinzas mais estreitas;
- `vanishingRouteLineEnabled(false)`;
- assinatura baseada somente na geometria principal;
- debounce e serialização de renderizações;
- listas vazias transitórias não limpam a rota;
- temas Navigation Day/Night;
- extrusão real dos edifícios.

## Validações executadas neste ambiente

- comparação integral entre a base 10.39.8 e os quatro arquivos funcionais alterados;
- confirmação do canal Flutter/Android e registro das Activities no Manifest;
- verificação de marcadores e hashes SHA-256;
- análise sintática do Kotlin com `kotlinc`: nenhum diagnóstico de parser; as referências Android/Mapbox ficam naturalmente sem resolução fora do classpath Gradle;
- conferência de balanceamento estrutural de Dart/Kotlin e leitura dos XMLs Android;
- criação do patch Git e reaplicação sobre uma cópia limpa do 10.39.8;
- comparação byte a byte dos arquivos após reaplicação.

## Limitação da validação

O ambiente de empacotamento não possui Flutter SDK nem o classpath Android/Mapbox baixado. Por isso não foi possível executar `flutter analyze`, `assembleDebug` ou instalar o APK em um dispositivo. O script incluído valida a aplicação correta do patch; o teste final de GPS, câmera e renderização deve ser feito no aparelho após um build limpo.

## Arquivos alterados

- `apps/driver_app/lib/controllers/driver_controller.dart`
- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXMap3DBuildingsController.kt`

## Conclusão

O problema não era somente visual. A implementação nativa existia, porém uma corrida restaurada podia permanecer no renderer Flutter antigo, e a Activity nativa ainda possuía três condições de corrida/estado. O Hotfix 10.39.9 corrige o caminho executado e estabiliza a inicialização da câmera, da route line, da recentralização e da dica de alternativas.
