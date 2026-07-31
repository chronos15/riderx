# RiderX Hotfix 10.40.31 — Mapbox Official Flow sem rastro

## Escopo

Refatoração da navegação Android do `driver_app` para aproximar o `PlatformView` principal do fluxo oficial do Mapbox Navigation SDK v3, preservando a UI Flutter e as integrações RiderX. Conforme solicitado nesta etapa, o **rastro percorrido RiderX foi removido** para reduzir processamento, memória e mutações de geometria.

Não foram alterados pagamentos, autenticação, aceite de chamadas, regras financeiras ou o desenho dos cards Flutter.

## 1. Diagnóstico antes da alteração

### Versão real instalada

O `apps/driver_app/android/app/build.gradle.kts` fixa Mapbox Navigation SDK **3.27.0**:

- `android-ndk27:3.27.0`;
- `ui-maps-ndk27:3.27.0`;
- `voice-ndk27:3.27.0`;
- `tripdata-ndk27:3.27.0`;
- `ui-components-ndk27:3.27.0`.

O repositório oficial enviado como referência usa `3.11.6`. Portanto, o hotfix reaproveita o **padrão arquitetural** dos exemplos e mantém as APIs já disponíveis na linha 3.27.0 do RiderX, sem trocar dependências.

### Observers encontrados no PlatformView

| Observer | Função anterior | Situação final |
|---|---|---|
| `LocationObserver` | recebia raw/enhanced e iniciava animação/previsão própria | alimenta diretamente provider e viewport |
| `RouteProgressObserver` | atualizava dados, enquanto o renderer próprio recortava a linha | atualiza viewport, route line oficial e telemetria |
| `RoutesObserver` | convertia rotas para annotations próprias | mantém estado RiderX e entrega `NavigationRoute` ao renderer oficial |
| `OffRouteObserver` | coexistia com watchdog de corredor e reroute complementar | apenas observa o estado oficial do SDK |

### Fontes de localização encontradas

1. `LocationMatcherResult.enhancedLocation` e `keyPoints` do Mapbox;
2. raw location do Mapbox, usado por métricas e pelo antigo watchdog;
3. Geolocator Flutter;
4. Supabase, usado para distribuir tracking ao cliente.

### Quem controlava o quê

| Responsabilidade | Antes | Depois |
|---|---|---|
| Puck | `displayLocation` derivada + transição customizada | `enhancedLocation + keyPoints` no `NavigationLocationProvider` |
| Bearing | filtro RiderX adicional | bearing/map matching do Mapbox |
| Câmera | viewport com posição diferente do puck em alguns momentos | mesma `enhancedLocation` do puck |
| Route line | `PolylineAnnotationManager` principal | `MapboxRouteLineApi/View` durante active guidance |
| Progresso visual | recorte manual em baixa frequência | vanishing route line oficial |
| Reroute | SDK + corredor RiderX + retries concorrentes | SDK como autoridade; retry próprio só para pedido inicial/mudança de destino |
| ETA/distância | Mapbox e tracker Flutter em paralelo | `RouteProgress` nativo em active guidance |
| Supabase | Geolocator ou enhanced conforme estado | enhancedLocation; fallback explícito e desacoplado |

## 2. Comparativo com os exemplos oficiais

| Padrão oficial | RiderX anterior | Hotfix 10.40.31 |
|---|---|---|
| `changePosition(enhancedLocation, keyPoints)` | criava posição visual secundária | aplicado diretamente |
| viewport recebe a enhancedLocation | câmera podia usar outra amostra | sincronizado |
| `RouteProgress` alimenta viewport | parcialmente aplicado | mantido e medido |
| `RoutesObserver` alimenta route line | annotations próprias | route line oficial |
| `updateWithRouteProgress` | corte manual da rota | aplicado |
| `updateTraveledRouteLine` | timer/índice próprio | aplicado |
| `findClosestRoute` | clique por annotation própria | hit test oficial |
| observers registrados uma vez | risco de duplicidade após recriação | registro/remoção centralizados |

## 3. Fluxo antigo

```text
LocationMatcherResult.enhancedLocation
        ↓
medir intervalo entre fixes
        ↓
filtrar bearing novamente
        ↓
criar displayLocation
        ↓
animar puck por até 1.350 ms
        ↓
agendar previsão própria
        ↓
NavigationLocationProvider

Em paralelo:
enhancedLocation → viewport/câmera
raw GPS → watchdog de corredor → reroute complementar
RouteProgress → timer/recorte manual de polyline
Geolocator → LiveRouteTracker → progresso/ETA/Supabase
```

O puck podia permanecer quase uma amostra atrás porque a animação procurava consumir a maior parte do intervalo até o próximo fix.

## 4. Fluxo novo

```text
Android Location
        ↓
Mapbox Navigation SDK 3.27.0
        ↓
LocationMatcherResult
├── enhancedLocation
└── keyPoints
        ↓
NavigationLocationProvider.changePosition
        ↓
puck nativo

A mesma enhancedLocation
        ↓
MapboxNavigationViewportDataSource
        ↓
NavigationCamera

RouteProgress
├── viewport
├── MapboxRouteLineApi/View
├── ETA/distância/manobra
└── telemetria RiderX throttled

NavigationRoute(s)
├── route line oficial
├── alternativas
├── seleção por findClosestRoute
└── viewport

Telemetria RiderX
├── Flutter UI throttled
├── fila latest-wins
├── Supabase assíncrono
└── client_app tracking
```

Não há rastro percorrido adicional nesta versão.

## 5. APIs oficiais utilizadas

- `NavigationLocationProvider`;
- `MapboxNavigationViewportDataSource`;
- `NavigationCamera`;
- `MapboxRouteLineApi`;
- `MapboxRouteLineView`;
- `MapboxRouteLineApiOptions`;
- `MapboxRouteLineViewOptions`;
- `RouteLineColorResources`;
- `LocationObserver`;
- `RouteProgressObserver`;
- `RoutesObserver`;
- `OffRouteObserver`;
- `OnIndicatorPositionChangedListener`;
- `findClosestRoute`;
- `getAlternativeMetadataFor`;
- `setNavigationRoutes`.

## 6. Alterações implementadas

### Localização e puck

- removida a duração baseada no intervalo do GPS;
- removidos `transitionBudget`, `positionDuration` e `bearingDuration`;
- removida `displayLocation`;
- removido filtro adicional do bearing;
- removida previsão/extrapolação visual RiderX;
- `enhancedLocation + keyPoints` chegam diretamente ao provider;
- Activities nativas também deixaram de forçar transições de 220/160 ms.

### Câmera

- a mesma enhancedLocation alimenta o viewport;
- não existe comando de câmera por fix;
- o viewport continua a receber progresso e rota;
- gesto coloca a câmera em `IDLE`;
- following só volta por `recenter`;
- NAV/TOP e 2D/3D continuam mudando overrides visuais, sem trocar a fonte de posição.

### Route line

Foi criada `RiderXOfficialRouteRenderer.kt`, isolada de Flutter, Supabase e regras da corrida.

Ela controla:

- rota principal;
- alternativas;
- casing e cores RiderX;
- atualização atômica de rotas;
- vanishing route line;
- atualização por `RouteProgress`;
- restauração após reload de style;
- seleção de alternativa por hit test oficial;
- cancelamento e remoção do listener no lifecycle.

O renderer por `PolylineAnnotationManager` permanece somente como fallback visual temporário quando ainda não existe uma `NavigationRoute` nativa. Ele é limpo assim que a rota oficial fica disponível.

### Rastro

Foram removidos:

- buffer `traveledTrailPoints`;
- chunks do rastro;
- contadores e timers do rastro;
- renderização da camada percorrida;
- reconstrução do histórico em cada atualização.

A parte já percorrida da rota é tratada apenas pelo vanishing route line oficial.

### Reroute e off-route

- removido o watchdog próprio de corredor;
- removida varredura de segmento em raw GPS;
- removido reroute forçado disparado em paralelo;
- `OffRouteObserver` apenas publica o estado do SDK;
- `RoutesObserver` aplica atomicamente a rota devolvida pelo Mapbox;
- retries RiderX permanecem apenas no pedido inicial/mudança de destino quando o router não responde.

### Flutter, Geolocator e Supabase

- Geolocator é cancelado durante active guidance normal;
- fallback passa por estados explícitos: `nativeActive`, `nativeSuspectedStall`, `fallbackStarting`, `fallbackActive`, `nativeRecovering`;
- stall precisa de 8 segundos + confirmação de 3 segundos;
- qualquer telemetria Mapbox válida cancela imediatamente o fallback;
- o tracker Dart só avança a rota quando a navegação nativa não está ativa ou o fallback foi confirmado;
- fila de upload continua com tamanho efetivo 1 e política latest-wins;
- fonte enviada durante active guidance: `mapbox_enhanced`.

### Métricas

Log Android `RiderXNavMetrics`, em janelas de 10 segundos:

- idade média/máxima da enhancedLocation;
- intervalo entre fixes;
- precisão e velocidade;
- distância raw versus enhanced;
- tempo médio/máximo de `changePosition`;
- tempo médio/máximo de atualização do viewport;
- tempo médio/máximo da route line;
- custo do fallback renderer;
- callback total;
- eventos Flutter;
- reroutes;
- observers/listeners ativos esperados;
- memória usada;
- frames acima de 16,6 ms, 33 ms e 50 ms.

Log Flutter `RiderXFlutterNavMetrics`:

- eventos aceitos/descartados;
- idade da telemetria;
- estado do pipeline;
- ativações de fallback;
- uploads enviados/descartados;
- notificações de UI;
- rebuilds do mapa;
- request em voo/fila.

## 7. Arquivos alterados

1. `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt`
2. `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXOfficialRouteRenderer.kt` — novo
3. `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
4. `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt`
5. `apps/driver_app/lib/controllers/driver_controller.dart`
6. `scripts/apply_hotfix_10_40_31_mapbox_official_flow.ps1` — novo
7. `scripts/validate_hotfix_10_40_31_mapbox_official_flow.ps1` — novo
8. `scripts/verify_hotfix_10_40_31.py` — novo
9. este relatório.

## 8. Funcionalidades preservadas

- UI Flutter e cards;
- NAV/TOP;
- 2D/3D;
- claro/escuro;
- Mapbox Standard;
- prédios 3D;
- puck nativo e seta simples;
- recentralização manual;
- rota principal e alternativas;
- toque em alternativa;
- vanishing route line;
- ETA, distância, progresso e instruções;
- reroute/off-route do Mapbox;
- voz existente;
- telemetria Flutter;
- Supabase e acompanhamento do cliente;
- free drive;
- active guidance;
- estado de chegada e fluxo da corrida.

Exceção deliberada: o rastro translúcido RiderX não foi preservado, conforme a solicitação desta etapa.

## 9. Validação executada neste ambiente

### Concluído

- auditoria do Gradle e do código;
- comparação com os exemplos oficiais enviados;
- verificação estrutural automatizada;
- busca por símbolos removidos;
- validação de delimitadores Kotlin/Dart;
- geração de patch e ZIP;
- confirmação de que o caminho normal não contém animação longa, previsão, filtro de bearing, corredor próprio ou rastro.

### Não executado neste ambiente

- `flutter pub get`;
- `flutter analyze`;
- `:app:compileDebugKotlin` completo;
- `flutter build apk --debug`;
- teste em aparelho e teste em rua.

Motivos objetivos:

- não há executável Flutter/Dart instalado no ambiente;
- o Gradle Wrapper tentou obter Gradle 8.13 em `services.gradle.org`, mas a sandbox não possui acesso de rede para esse download;
- não há dispositivo Android ligado.

Nenhum APK foi fabricado ou marcado como aprovado sem compilação real.

## 10. Plano de teste obrigatório no Windows/aparelho

Execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\validate_hotfix_10_40_31_mapbox_official_flow.ps1 `
  -Action all
```

Depois valide os 30 cenários do prompt, com atenção especial a:

- reta a 30/50/80 km/h;
- esquina de 90 graus e rotatória;
- rua paralela;
- off-route/reroute;
- troca de alternativa;
- NAV/TOP e 2D/3D;
- reload do Standard;
- gesto e recentralização;
- background/foreground;
- segunda corrida;
- 30 minutos de uso;
- cliente acompanhando o motorista.

Colete `RiderXNavMetrics` e `RiderXFlutterNavMetrics` antes e depois na mesma rota e aparelho.

## 11. Critérios que precisam ser confirmados em rua

- puck não permanece uma amostra atrás;
- puck e câmera não divergem;
- a seta não corta a curva tarde;
- route line não pisca no reroute;
- alternativa selecionada torna-se principal sem flash;
- não há regressão no Standard/3D;
- fallback Geolocator não ativa em operação normal;
- memória e listeners não crescem após segunda corrida;
- cliente recebe a mesma enhancedLocation publicada pelo motorista.

## 12. Riscos restantes

1. O repositório oficial enviado está em 3.11.6, enquanto o RiderX está em 3.27.0; as APIs usadas já existem no projeto, mas a compilação Kotlin local precisa confirmar as assinaturas finais do pacote NDK 27.
2. O `routeLineBelowLayerId("road-label")` depende do style; no Mapbox Standard o componente usa o slot compatível do style. Deve ser conferido visualmente em claro/escuro.
3. O fallback de polyline Flutter permanece para a janela anterior à primeira `NavigationRoute`; ele não recebe progresso e é removido quando a rota oficial chega.
4. A qualidade final depende da cadência/precisão GNSS do aparelho e deve ser comparada na mesma rota usada no diagnóstico anterior.
5. Build, APK e métricas reais não podem ser declarados aprovados até a execução do script e dos testes físicos.

## 13. Regra final aplicada

> O Mapbox controla localização, puck, câmera, progresso, route line, off-route e reroute. O RiderX observa, personaliza e integra, sem inserir processamento no caminho crítico visual.
