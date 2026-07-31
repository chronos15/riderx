# Relatório de validação — Hotfix 10.39.10

## Falha real encontrada

A auditoria encontrou **dois motores diferentes** no app do motorista:

1. `RiderXNavigationActivity.kt`, usando o Navigation SDK nativo do Android;
2. `DriverOperationPage -> AppMapView -> MapboxAppMapView`, usando o Maps SDK Flutter.

Os Hotfixes 10.39.8/10.39.9 concentravam as alterações na primeira implementação. Porém, a tela Flutter continua sendo a navegação exibida quando a abertura automática está desativada, quando o motorista retorna da Activity, quando outro provedor está configurado ou quando a Activity nativa não é iniciada. Essa tela conservava os valores antigos e por isso visualmente parecia que nada tinha sido aplicado.

## Evidências encontradas no código executado pela tela Flutter

Antes deste hotfix:

- zoom NAV: `17.8`;
- linha azul: `7.8 px`;
- contorno: `12 px`;
- escala da seta: `0.25`;
- NAV/TOP e acompanhamento da câmera usavam a mesma variável;
- o botão de recentralização era sempre exibido;
- não havia evento de pan/zoom para interromper o acompanhamento;
- a dica de rota alternativa era permanente;
- todo rebuild, inclusive atualização de GPS/heading, chamava `_scheduleSync()`;
- `_syncRoute()` removia as anotações antes de criar a nova rota;
- lista vazia transitória apagava a rota atual;
- o 3D dependia exclusivamente da fonte `composite`.

## Correções aplicadas no fluxo Flutter real da corrida

- zoom NAV por orientação: `19.45` retrato e `19.65` paisagem;
- pitch NAV/3D: `60°`;
- linha principal: contorno `38 px`, azul `26 px`;
- Top View: contorno `24 px`, azul `16 px`;
- seta ativa: `0.60` em NAV e `0.42` em Top View;
- Free Drive/fallback permanece compacto: `0.13`/`0.10`;
- acompanhamento separado de NAV/TOP;
- pan ou zoom manual solta a câmera imediatamente;
- recentralização aparece apenas após gesto e só retoma ao tocar no botão;
- atualização do veículo sincroniza apenas veículo/câmera, não a rota;
- troca da polyline é atômica: cria a nova, publica e depois remove a anterior;
- lista vazia transitória mantém a última rota válida durante a corrida;
- dica de rota alternativa aparece após toque e expira em cinco segundos;
- estilos `navigation-day-v1` e `navigation-night-v1` na corrida;
- edifícios continuam com `FillExtrusionLayer`, detectando a fonte usada pelo estilo.

## Validações executadas

- `git diff --check`: aprovado;
- assertivas estruturais para todos os comportamentos acima: aprovadas;
- delimitadores Dart dos quatro arquivos alterados: balanceados;
- caminho de renderização conferido desde `DriverOperationPage` até `MapWidget`;
- versão do app motorista incrementada para `1.0.13+28`;
- patch reaplicado sobre cópia limpa e comparado por hash;
- estrutura dos ZIPs validada após extração.

## Limitação do ambiente

Este ambiente não contém Flutter SDK nem Android SDK configurados. Portanto, não foi possível executar `flutter analyze`, `flutter test`, `flutter run` ou compilar APK. O script `scripts/verify_hotfix_10_39_10.ps1` valida a estrutura e os pontos funcionais; a compilação final precisa ser executada no ambiente Flutter do projeto.
