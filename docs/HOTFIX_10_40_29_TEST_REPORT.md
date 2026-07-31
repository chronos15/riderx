# RiderX Hotfix 10.40.29 — Relatório de validação e testes

## Resultado desta entrega

A arquitetura e as validações estáticas foram executadas. Não foi possível concluir o build Android neste ambiente porque o Gradle Wrapper tentou obter `gradle-8.13-bin.zip` em `services.gradle.org` e a execução não possui acesso externo. O Flutter SDK também não está instalado neste ambiente.

Por isso, este relatório não declara APK aprovado, 60 FPS, melhoria percentual ou validação física concluída.

## Validações executadas

| Verificação | Resultado |
|---|---|
| Delimitadores Kotlin/Dart, ignorando strings e comentários | Aprovado |
| Parser Kotlin sem classpath Android/Mapbox | Sem erro sintático; referências externas não resolvidas eram esperadas |
| NDK no módulo | `28.2.13676358` |
| `BuildConfig` no arquivo nativo | 0 ocorrências |
| `deleteAll()` no renderer nativo | Antes: 3; depois: 0 |
| Handler Flutter de `nativeNavigationTelemetry` | Antes: ausente; depois: presente |
| Listener de rota no renderer nativo | 1 registro, feito na criação do manager |
| Managers de rota/rastro persistentes | Presente |
| Guarda contra Geolocator concorrente | Presente |
| Fila latest-only para Supabase | Presente |
| Origem `mapbox_enhanced` persistida | Presente |
| FrameMetrics debug | Presente |
| Build Gradle | Bloqueado antes da compilação pelo download do wrapper |
| `flutter analyze` | Não executado; Flutter indisponível neste ambiente |
| Teste em aparelho | Pendente |

## Comparativo arquitetural

| Item | 10.40.28 | 10.40.29 |
|---|---|---|
| Telemetria nativa consumida pelo Flutter | Não | Sim, evento agrupado |
| Geolocator durante Active Guidance | Concorrente | Cancelado; fallback por watchdog |
| ETA/progresso durante Active Guidance | Tracker Flutter + Mapbox | RouteProgress Mapbox |
| Upload principal | Geolocator | `mapbox_enhanced` |
| Fila de upload | posição pendente simples | latest-only, throttle e descarte |
| Rota nativa | manager reutilizado, mas limpeza integral | annotations persistentes e update individual |
| Rastro | lista limitada, ainda reconstruída | blocos incrementais estáveis |
| Manobras após reroute | podiam permanecer da rota anterior | enviadas pelo novo DirectionsRoute nativo |
| Reroute complementar | cooldown | máquina de estados + request único |
| Frame pacing | sem contagem detalhada | >16,6 ms, >33 ms e >50 ms |

## Métricas antes e depois

### Métricas reais de aparelho

Não disponíveis nesta execução. Devem ser recolhidas com os comandos abaixo.

### Métricas estruturais verificáveis

- `deleteAll()` no renderer nativo: `3 → 0`.
- consumo Flutter de `nativeNavigationTelemetry`: `0 → 1 handler`.
- click listener nativo: permanece `1`, agora explicitamente preso ao lifecycle do manager.
- upload agora transporta `source` e timestamp da posição oficial.

## Comandos de medição

```powershell
adb logcat -c
adb logcat -s RiderXNavMetrics flutter
```

Filtrar apenas os resumos Flutter:

```powershell
adb logcat | Select-String "RiderXFlutterNavMetrics"
```

Capturar memória e renderização:

```powershell
adb shell dumpsys meminfo com.insiders.ridexdriver
adb shell dumpsys gfxinfo com.insiders.ridexdriver reset
# conduzir o cenário
adb shell dumpsys gfxinfo com.insiders.ridexdriver framestats
```

## Matriz obrigatória para aparelho real

| # | Cenário | Estado nesta entrega | Evidência a recolher |
|---:|---|---|---|
| 1 | Parado 30 s | Preparado | bearing estável, zero previsão, trail sem crescer |
| 2 | 0–20 km/h | Preparado | transição adaptativa e sem salto inicial |
| 3 | Reta 40 km/h | Preparado | puck/câmera sincronizados |
| 4 | Reta 80 km/h | Preparado | cadência, look-ahead e frames |
| 5 | Conversão 90° | Preparado | bearing responde sem overshoot |
| 6 | Curva progressiva | Preparado | filtro angular não atrasa excessivamente |
| 7 | Rotatória | Preparado | índice de etapa e manobra nativos |
| 8 | Retorno fechado | Preparado | rotação rápida, não instantânea |
| 9 | Ruas paralelas | Preparado | corredor + múltiplas amostras |
| 10 | Entrada em estacionamento | Preparado | candidato sem reroute prematuro |
| 11 | Saída da rota | Preparado | estado candidate → confirmed → requesting |
| 12 | Retorno à rota | Preparado | cancelamento do candidato/cooldown |
| 13 | Reroute com internet lenta | Preparado | um request em voo e rota antiga visível |
| 14 | Precisão >30 m | Preparado | previsão bloqueada e bearing conservador |
| 15 | Fix atrasando 2 s | Preparado | previsão curta, no máximo 8 m |
| 16 | Fix atrasando 5 s | Preparado | parada controlada/fallback; sem extrapolação longa |
| 17 | Perda temporária de GPS | Preparado | watchdog de telemetria e recuperação automática |
| 18 | Corrida 5 min | Pendente em aparelho | FPS, memória, reroutes |
| 19 | Corrida 30 min | Pendente em aparelho | tendência de memória e trail |
| 20 | Simulação 2 h | Pendente em aparelho | custo constante e limite de pontos |
| 21 | 2D | Preparado | câmera e puck |
| 22 | 3D | Preparado | layers e prédios |
| 23 | NAV | Preparado | following e bearing |
| 24 | TOP | Preparado | bearing override e zoom |
| 25 | Tema claro | Preparado | contraste da rota |
| 26 | Tema escuro | Preparado | contraste da rota |
| 27 | Arrastar mapa | Preparado | câmera fica idle |
| 28 | Recentrar | Preparado | retorno explícito ao following |
| 29 | Selecionar alternativa | Preparado | um único callback e nova rota/steps |
| 30 | Reroutes consecutivos | Preparado | cooldown e sem requests duplicados |

“Preparado” significa que existe suporte de código e instrumentação; não equivale a aprovação física.

## Critérios de aprovação recomendados

Execute pelo menos três viagens reais em aparelho intermediário e compare janelas de 10 s:

- nenhuma sequência regular de movimento curto seguida de longa parada;
- `over50` próximo de zero fora de troca de estilo/abertura de tela;
- `routeMaxMs` e `trailMaxMs` sem crescimento por duração da corrida;
- `fallbacks=0` em condições normais;
- `nativeDiscarded` baixo e explicado por duplicidade/out-of-order;
- um reroute concluído por desvio real;
- `current_location_source=mapbox_enhanced` durante corrida normal;
- posição do cliente visualmente coerente com o puck, respeitando latência de rede.
