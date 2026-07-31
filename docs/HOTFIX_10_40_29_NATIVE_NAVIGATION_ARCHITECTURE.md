# RiderX Hotfix 10.40.29 — Arquitetura final da navegação nativa

## Escopo

Este hotfix altera somente a navegação e a telemetria do `driver_app`. Não altera pagamentos, autenticação, aceite de chamadas, cálculo financeiro, layout dos cards ou regras da corrida.

## Diagnóstico anterior às alterações

### Fontes de localização encontradas

1. `MapboxNavigation` no Android nativo:
   - `onNewRawLocation`;
   - `onNewLocationMatcherResult`;
   - `enhancedLocation`;
   - `RouteProgressObserver`;
   - `OffRouteObserver`;
   - `RoutesObserver`.
2. `Geolocator` no Flutter:
   - `LocationService.positionStream()`;
   - `DriverController._handlePosition()`;
   - atualização própria de bearing;
   - `LiveRouteTracker.advance()`;
   - upload para `update_driver_location_rpc`.
3. Supabase Realtime:
   - distribuição da última posição armazenada para o cliente;
   - não desenhava diretamente o puck, mas podia divergir visualmente quando recebia uma amostra diferente da usada pelo Mapbox.

### Quem controlava cada estado

| Estado | Fluxo anterior |
|---|---|
| Puck | Mapbox `enhancedLocation` |
| Câmera | `NavigationCamera` + `MapboxNavigationViewportDataSource` |
| Bearing visual | filtro nativo, mas Flutter mantinha bearing próprio em paralelo |
| ETA e distância | Flutter `LiveRouteTracker` e dados da rota, em paralelo ao `RouteProgress` |
| Progresso | Mapbox nativo e `LiveRouteTracker.advance()` |
| Off-route/reroute | Mapbox + watchdog nativo + candidato Flutter |
| Supabase | posição do Geolocator Flutter |
| Cliente | posição publicada pelo Flutter/Supabase, potencialmente diferente do puck |

### Fluxo antigo

```text
Android GNSS ────────────────┐
                             ▼
                    Mapbox Navigation SDK
                             ▼
              enhancedLocation / RouteProgress
                   ▼                 ▼
              puck/câmera       rota/reroute

Android GNSS ──► Geolocator Flutter ──► _handlePosition
                                      ├─► bearing Flutter
                                      ├─► LiveRouteTracker.advance
                                      ├─► ETA/distância Flutter
                                      └─► Supabase ──► client_app
```

A duplicidade não era apenas de leitura: os dois pipelines podiam escrever posição, bearing, progresso e ETA em momentos distintos.

### Pontos de custo identificados

- Recriação e limpeza integral de annotations da rota com `deleteAll()` no renderer nativo.
- Cópia/reconstrução do rastro inteiro conforme a corrida crescia.
- Busca de corredor de rota e fallback de reroute concorrendo com o SDK.
- Eventos separados ou não consumidos entre Kotlin e Flutter.
- `notifyListeners()` e rebuilds amplos em atualizações de localização.
- Uploads sem identificação explícita da fonte da amostra.
- Listener de rota suscetível a registro repetido se fosse movido para `renderRoutes()`.

## Plano de migração executado

### Etapa A — Telemetria nativa agrupada

O Kotlin emite um único evento `nativeNavigationTelemetry`, limitado a 750 ms, contendo:

- latitude/longitude;
- bearing, velocidade, precisão e altitude;
- distância e duração restantes;
- fração de progresso;
- off-route;
- stale state;
- índice da geometria;
- etapa atual;
- distância até a próxima manobra;
- estado de progresso e chegada;
- timestamp da `enhancedLocation`.

O `NativeFreeDriveNavigationMap` valida, converte e entrega esse objeto ao `DriverController` em uma única chamada.

### Etapa B — Geolocator sem concorrência

Quando `nativeGuidanceActive == true`:

- o stream Geolocator é cancelado;
- `_handlePosition()` ignora posições enquanto o fallback não estiver ativo;
- um watchdog de quatro segundos habilita Geolocator em baixa frequência apenas quando a telemetria nativa deixou de chegar;
- assim que uma nova `enhancedLocation` válida chega, o fallback é cancelado automaticamente.

O fallback nunca controla o puck nativo, a câmera ou o reroute Mapbox.

### Etapa C — RouteProgress como autoridade

`RouteProgressObserver` fornece ao Flutter:

- `distanceRemaining`;
- `durationRemaining`;
- `fractionTraveled`;
- `stale`;
- `currentRouteGeometryIndex`;
- `currentStepProgress.stepIndex`;
- distância restante da etapa;
- estado de chegada.

O tracker Flutter permanece apenas para modo sem navegação nativa ou fallback. A chamada `_advanceActiveRoute()` está guardada para não avançar uma segunda rota durante Active Guidance normal.

A atualização de rota nativa também envia as etapas reais do novo `DirectionsRoute`. Isso mantém texto, tipo, modificador, bearings e índice de manobra coerentes após reroute ou seleção de alternativa.

### Etapa D — Supabase e live tracking unificados

O controller mantém uma fila de tamanho um:

- somente a amostra mais recente permanece;
- posições antigas são descartadas;
- não há acúmulo de requests;
- intervalo normal de corrida: aproximadamente 1 segundo;
- envio antecipado permitido após deslocamento relevante e janela mínima;
- cada amostra inclui `source`.

Durante Active Guidance, a origem enviada é `mapbox_enhanced`.

A migração `034_hotfix_10_40_29_native_navigation_telemetry.sql`:

- adiciona `ride_locations.source`;
- adiciona `drivers.current_location_source`;
- rejeita amostras antigas;
- impede fallback atrasado de sobrescrever uma enhancedLocation mais recente;
- mantém o mesmo canal Realtime já utilizado pelo cliente.

### Etapa E — Polyline persistente

Os managers são criados uma vez e reutilizados:

- `routeManager` para alternativas;
- `remainingRouteManager` para rota principal/casing;
- `traveledRouteManager` para o rastro.

Cada annotation possui uma chave estável. A geometria e o estilo são atualizados com `manager.update(annotation)` somente quando o hash ou estilo realmente mudou.

No caminho nativo de Active Guidance:

- não há `deleteAll()` por atualização normal;
- não são gerados IDs novos para uma geometria já existente;
- uma annotation obsoleta é removida individualmente somente quando deixa de fazer parte do conjunto;
- a rota antiga permanece até a nova rota estar pronta, reduzindo a janela visual de troca.

A API oficial de route line não foi introduzida neste hotfix para evitar atualizar dependências ou alterar o desenho já aprovado. Foi mantido um renderer persistente compatível com a versão atual do Maps SDK.

### Etapa F — Rastro incremental

O rastro possui:

- limite de aproximadamente 900 pontos;
- espaçamento adaptativo por velocidade;
- ausência de ponto novo quando parado ou quase sem deslocamento;
- compactação progressiva;
- blocos estáveis de 72 pontos;
- atualização somente do último bloco na maioria dos fixes.

Blocos históricos não são copiados nem reenviados se o hash não mudou.

### Etapa G — Listeners e lifecycle

- O listener de rota alternativa é registrado uma única vez ao criar o manager.
- Observers de localização, rota, progresso e off-route são removidos em `dispose()`.
- Managers são removidos no encerramento do PlatformView.
- O executor de sincronização de rota é encerrado.
- A previsão visual é invalidada por revisão, impedindo jobs antigos de aplicar posição.
- O listener de `FrameMetrics` e sua `HandlerThread` são removidos/encerrados.

### Etapa H — Extrapolação curta e segura

A previsão visual adicional só é considerada quando:

- o fix aprimorado ultrapassou a cadência esperada;
- velocidade é pelo menos aproximadamente 1 m/s;
- precisão é de até 25 m;
- timestamp é recente;
- não há off-route;
- o progresso não está stale;
- não há curva complexa próxima.

Limites aplicados:

- horizonte de aproximadamente 0,22 a 0,45 s;
- distância máxima de 8 m;
- idade máxima do fix de 2 s;
- invalidação imediata quando chega fix real;
- nunca enviada ao Flutter ou Supabase.

A diferença entre posição prevista e fix real é contabilizada nas métricas de debug.

### Etapa I — Puck e câmera sincronizados

- Puck e viewport usam o mesmo `Location` apresentado.
- A duração da transição acompanha a cadência recente dos fixes, em vez de uma duração universal curta.
- A câmera não chama `requestNavigationCameraToFollowing()` a cada localização.
- Gestos colocam a câmera em idle.
- Following só é restaurado pela ação explícita de recentralização.
- Bearing visual usa menor distância angular e resposta adaptada à velocidade/curva.

### Etapa J — Métricas

#### Android nativo — log `RiderXNavMetrics`

Resumo em janela de 10 segundos:

- raw/enhanced fixes;
- intervalo esperado;
- precisão e velocidade médias;
- distância raw ↔ enhanced;
- callback médio/máximo;
- atualização da rota média/máxima;
- atualização do rastro média/máxima;
- pontos do rastro;
- eventos enviados ao Flutter;
- previsões aceites/rejeitadas e erro médio;
- estado/quantidade de reroutes;
- frames totais e acima de 16,6/33/50 ms.

#### Flutter — log `RiderXFlutterNavMetrics`

- eventos nativos aceites/descartados;
- idade da última telemetria;
- ativações de fallback;
- fonte atual;
- uploads enviados/descartados;
- notificações de UI;
- rebuilds do mapa;
- estado da fila e request em voo.

## Fluxo novo

```text
Android GNSS
    ↓
Mapbox Navigation SDK
    ↓
rawLocation + enhancedLocation
    ↓
map matching
    ├─► puck + NavigationCamera
    ├─► RouteProgress
    ├─► OffRouteObserver / reroute
    └─► nativeNavigationTelemetry (throttled)
              ↓
       DriverController Flutter
       atualização agrupada de UI
              ↓
       fila latest-only (1 s)
              ↓
            Supabase
              ↓
       client_app live tracking

Geolocator Flutter
    └─► somente fora de Active Guidance ou fallback após watchdog
```

## Arquivos de código alterados

1. `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt`
2. `apps/driver_app/lib/controllers/driver_controller.dart`
3. `apps/driver_app/lib/services/ride_service.dart`
4. `apps/driver_app/lib/views/home/driver_operation_page.dart`
5. `apps/driver_app/lib/widgets/app_map_view.dart`
6. `apps/driver_app/lib/widgets/map_models.dart`
7. `apps/driver_app/lib/widgets/native_free_drive_navigation_map.dart`
8. `supabase/migrations/034_hotfix_10_40_29_native_navigation_telemetry.sql`

## Compatibilidade preservada

- package Android atual;
- Mapbox atual do projeto;
- NDK `28.2.13676358`;
- Kotlin DSL;
- 2D/3D;
- NAV/TOP;
- temas claro/escuro;
- prédios 3D;
- alternativas clicáveis;
- botão de recentralização;
- fluxo da corrida e integração Realtime.

## Riscos restantes

1. A qualidade visual continua limitada pelo GNSS, antena, chipset, economia de bateria, túneis e multipath urbano.
2. A extrapolação adicional é deliberadamente pequena; atrasos de 5 segundos causarão parada controlada, não deslocamento inventado.
3. O renderer persistente usa Annotation API atual. Uma futura migração para o componente oficial Route Line pode disponibilizar vanishing route line mais completo, mas deve ser feita com build e regressão visual dedicados.
4. Métricas de aparelho real ainda são necessárias para calibrar thresholds de bearing, rastro e corredor em diferentes fabricantes.
5. A migração Supabase deve ser publicada antes de testar a nova coluna `source`.
