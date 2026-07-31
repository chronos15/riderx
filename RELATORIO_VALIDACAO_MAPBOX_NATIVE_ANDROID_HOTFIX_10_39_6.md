# Relatório de validação — Rider X Hotfix 10.39.6

## Problemas tratados

1. O Free Drive ainda exigia abrir um menu separado; o botão de expansão do mapa inicial abria apenas um mapa Flutter.
2. Alguns cards/status da Activity nativa permaneciam escuros mesmo quando o tema do Rider X estava claro.

## Correções confirmadas

- `_MapPreviewCard._openExpandedMap` chama `NativeMapboxNavigationService.startFreeDrive`.
- O fallback `DriverFullMapPage` permanece para plataformas sem a Activity Android.
- `RiderXNavigationActivity.applyNavigationChromeTheme` aplica cores explícitas conforme `EXTRA_DARK_THEME`.
- Card de progresso, controles, status e dica de alternativas recebem superfícies claras no light mode.
- `riderx_nav_status.xml` usa recursos `values`/`values-night`, sem cor escura fixa.
- `android:forceDarkAllowed=false` foi adicionado aos temas da navegação.

## Validações executadas

- Parsing XML dos layouts, estilos, cores e drawable alterados: aprovado.
- Balanceamento estrutural de chaves/parênteses em Dart e Kotlin: aprovado.
- Comparação do patch com a base raiz auditada do Hotfix 10.39.5.1: somente os arquivos listados no README foram alterados.
- O ZIP completo foi empacotado sem pasta externa: `apps`, `supabase`, `scripts` e os demais diretórios ficam diretamente na raiz do arquivo.

## Limitação do ambiente

O ambiente de geração não possui Flutter/Android SDK nem o token secreto Mapbox Downloads. Por isso, o build Gradle completo deve ser confirmado no computador de desenvolvimento.
