# Relatório de validação — Hotfix 10.39.5

## Escopo funcional

- Activity Mapbox nativa Android com layouts independentes para retrato e paisagem;
- câmera mais próxima, inclinada e com recentralização exclusivamente manual após interação no mapa;
- puck oficial ampliado em aproximadamente 150% e orientado pelo rumo da via;
- polyline larga, estável e com fila serial de renderização;
- reroute, manobras, ETA, voz e limite de velocidade da via;
- dica de rota alternativa exibida somente após toque no mapa, durante 5 segundos;
- Free Drive sem rota;
- preferência entre Mapbox, Waze e Google Maps, com abertura automática opcional;
- sincronização Realtime da rota Mapbox principal selecionada pelo motorista para o app Cliente.

## Verificações executadas

- comparação entre o Hotfix 10.39.4 e o 10.39.5: 21 arquivos adicionados ou modificados;
- parsing dos 13 XML Android do app Motorista, sem erro;
- confirmação de que os layouts retrato e paisagem expõem os mesmos IDs exigidos pelo ViewBinding;
- verificação estrutural de chaves, parênteses, strings e comentários nos arquivos Dart e Kotlin alterados;
- verificação sintática Kotlin sem dependências, sem diagnósticos de parser (`expecting`, `unexpected tokens`, string ou comentário não fechado);
- `git diff --check` executado com suporte a CRLF, sem erro de whitespace funcional;
- confirmação do puck oficial `mapbox_navigation_puck_icon` e de `PuckBearing.COURSE`;
- confirmação da escala 2.65 → 3.85, aproximadamente 150% da escala anterior;
- confirmação da câmera padrão em zoom 18.65 no retrato e 18.85 na paisagem, com pitch de 60 graus no modo NAV/3D;
- confirmação de `vanishingRouteLineEnabled(false)`;
- confirmação de que `RouteProgressObserver` não chama `setNavigationRoutes` nem redesenha a route line;
- confirmação da fila de renderização sem cancelamento concorrente e sem limpeza da linha anterior durante atualização ou reroute;
- confirmação de que listas vazias transitórias do SDK não removem a linha;
- confirmação do reroute nativo e do `OffRouteObserver`;
- confirmação da dica temporária com duração de 5 segundos e recentralização por botão;
- confirmação do `MapboxSpeedInfoApi`/`MapboxSpeedInfoView` para limite e velocidade;
- validação do deep link do Google Maps com `driving` ou `two-wheeler` e da opção Waze;
- confirmação da persistência via SharedPreferences e consumo único da abertura automática;
- revisão da tabela, RLS, Realtime e RPC `upsert_ride_navigation_route_rpc`;
- confirmação da decodificação polyline5/polyline6 e assinatura Realtime no app Cliente;
- busca por tokens secretos `sk.*` nos arquivos alterados: nenhum token secreto incluído;
- teste de integridade dos ZIPs;
- reaplicação do patch ZIP sobre uma cópia limpa do Hotfix 10.39.4, com comparação integral idêntica ao projeto final;
- `git apply --check` e reaplicação do patch Git sobre uma cópia limpa, também com comparação integral idêntica.

## Limitações do ambiente

O ambiente de geração não possui Flutter/Android SDK configurado nem o token secreto Mapbox Downloads. Portanto, não foi possível executar `flutter analyze`, o build Gradle completo ou gerar APK. A validação final precisa ser executada em um aparelho Android real, incluindo rotação, condução fora da rota, seleção de alternativa, limite de velocidade e alternância entre Mapbox/Waze/Google Maps.
