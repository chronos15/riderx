# Arquitetura da navegação — Hotfix 10.38

## Componentes

### `DriverOperationPage`

Responsável pela camada de UI da navegação:

- `_NavigationBanner`
- `_NavigationSpeedPanel`
- `_NavigationActionRail`
- `_NavigationEtaPanel`
- `_AlternativeRouteHint`

Mantém dois estados independentes:

```dart
_navigationCameraMode // navegação ou top view
_navigation3D         // 2D ou 3D
```

### `MapboxAppMapView` do Motorista

Responsável por:

- câmera orientada pelo bearing da rota;
- câmera norte para cima no top view;
- pitch 0 em 2D;
- pitch elevado e edifícios extrudados em 3D;
- seta animada seguindo a posição projetada na rota;
- renderização da rota principal e das alternativas;
- detecção geométrica do toque em uma rota alternativa.

A seleção por toque calcula a menor distância entre o ponto tocado e as polylines alternativas, usando tolerância ajustada pelo nível de zoom.

### `DriverController`

Mantém:

- lista de alternativas em `activeRouteOptions`;
- índice da rota ativa;
- geometria ativa;
- passos de navegação;
- limites de velocidade por segmento;
- snap e progresso na rota.

`selectActiveRouteOption` troca a alternativa sem recriar a corrida e recalcula o progresso usando a posição atual do motorista.

### `route_directions`

A Edge Function usa Mapbox Directions com:

```text
alternatives=true
steps=true
geometries=geojson
overview=full
annotations=distance,duration,maxspeed
```

O resultado é normalizado para os apps, evitando acoplamento direto da UI ao JSON bruto da API externa.

## Fluxo de seleção de rota

1. Mapbox devolve a rota principal e alternativas.
2. O controller guarda todas as opções.
3. A principal é renderizada em azul e as demais em cinza.
4. O motorista toca numa rota cinza.
5. O mapa identifica a alternativa mais próxima do toque.
6. `selectActiveRouteOption` atualiza geometria, ETA, manobras e limites.
7. A rota selecionada passa a ser azul imediatamente.

## Comportamento do cliente

O cliente não recebe os controles de navegação. Durante uma corrida, sua câmera permanece em top view, acompanha a posição do motorista e mostra a rota restante de forma limpa.
