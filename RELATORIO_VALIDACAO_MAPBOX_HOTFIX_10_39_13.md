# Relatório de validação — RiderX Hotfix 10.39.13

## Causa identificada

A largura excessiva vinha diretamente dos valores `38/26` usados no mapa Flutter durante a corrida e das expressões nativas que chegavam a `96/82`.

O desaparecimento em zoom menor não era um problema da geometria da rota. O gerenciador Flutter era criado abaixo do primeiro layer `symbol` encontrado. Esse layer não representa necessariamente o fim das camadas físicas do estilo; outras camadas de rua podiam ser desenhadas depois e cobrir a polyline.

A alternativa usava `#7D8794`, com baixa separação visual em relação às ruas claras e cinzas do estilo diurno.

## Arquivos funcionais alterados

- `apps/driver_app/lib/widgets/mapbox_app_map_view.dart`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/pubspec.yaml`

## Validações realizadas

- comparação do código antes e depois;
- verificação dos novos valores de largura;
- verificação da nova busca de âncora acima de todas as camadas físicas;
- verificação das cores específicas das alternativas por tema;
- confirmação de que `_hideNavigationTrafficLayers` continua chamado;
- confirmação de que a polyline principal continua azul `#2679FF`;
- confirmação de que os controles NAV/TOP e 2D/3D permanecem no projeto;
- reaplicação do patch sobre uma cópia limpa do Hotfix 10.39.12;
- comparação por hash dos arquivos alterados.

## Limitação

Este ambiente não contém Flutter SDK nem Android SDK. Portanto, `flutter analyze`, compilação e teste visual em dispositivo devem ser executados localmente pelo script incluído.
