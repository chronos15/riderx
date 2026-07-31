# RiderX Hotfix 10.40.13 — polyline abaixo do puck nativo

## Problema

Na navegação do Motorista, o gerenciador de polyline era recriado depois que o
Location Component já estava ativo. Como annotations novas podem ser inseridas
no topo do estilo, a rota acabava cobrindo a seta/puck nativo do Mapbox.

`lineSortKey` organiza somente as linhas dentro do mesmo gerenciador. Ele não
altera a posição da camada da rota em relação à camada do Location Component.

## Correção

A rota nativa agora usa `AnnotationConfig` com:

```kotlin
belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER
```

Além disso, a posição da camada é reforçada após a criação por até 12 tentativas
curtas. Isso cobre aparelhos em que a camada do puck é publicada alguns frames
depois do callback de estilo.

A ordem final é:

1. mapa, ruas e prédios;
2. polyline e rotas alternativas;
3. bolinha de origem;
4. puck/seta nativa do Mapbox;
5. pin de destino e UI Flutter.

O mapa Flutter de contingência também procura a camada nativa do puck antes de
criar a rota.

## Versão

Motorista: `1.0.29+45`.

## Execução

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_13_route_below_puck.ps1 `
  -Action run
```

Validação:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_13_route_below_puck.ps1 `
  -Action validate
```

APK debug:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_13_route_below_puck.ps1 `
  -Action apk-debug
```

Não exige alteração no Supabase nem publicação de Edge Functions.
