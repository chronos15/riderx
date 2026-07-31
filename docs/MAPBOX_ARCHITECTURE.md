# Arquitetura Mapbox do Rider X

## Fluxo de localização e rota

```text
Cliente/Motorista
  ├─ SearchBox suggest → places_autocomplete
  ├─ SearchBox retrieve → places_autocomplete
  ├─ geocode/reverse → route_directions
  └─ route driving-traffic → route_directions
                                 ├─ geometria GeoJSON
                                 ├─ distância/duração
                                 ├─ waypoints ajustados à via
                                 └─ steps/manobras/voz
```

As chamadas externas são centralizadas em Supabase Edge Functions. Isso evita duplicar regras, permite trocar limites e perfis em um único ponto e mantém o comportamento consistente entre Cliente e Motorista.

## Apps Flutter

`AppMapView` é a interface neutra. A implementação única é `MapboxAppMapView`.

Responsabilidades:

- selecionar o estilo claro/escuro;
- desenhar duas linhas de rota, sombra e linha principal;
- desenhar origem/destino;
- desenhar veículo principal e frota próxima;
- interpolar posição e bearing para evitar saltos;
- enquadrar a rota;
- manter câmera 3D seguindo o veículo durante navegação;
- preservar gestos, logo e atribuição.

Os controllers usam `core/maps/app_lat_lng.dart`, evitando dependência em tipos de qualquer SDK de mapas.

## Motorista

O motorista recebe `navigation_steps` da Directions API. O controller seleciona a etapa ativa com base na posição atual e avanço da rota. A tela mostra a manobra atual e seguinte, mantém o mapa orientado para frente e anuncia a instrução pelo TTS do dispositivo.

Ao sair da rota, o fluxo atual solicita nova rota ao Mapbox usando posição, precisão e bearing atuais. A nova geometria substitui a polyline somente depois de validada.

## Cliente

Antes da corrida, o mapa enquadra origem, destino e polyline. Após o aceite, acompanha o veículo em tempo real, exibe a rota correta para o estado da corrida e mantém a câmera ajustada sem bloquear zoom ou arrasto.

## Painel Admin

O painel usa Mapbox GL JS:

- mapa operacional com motoristas e corridas;
- rotação de veículos por bearing;
- auto-fit dos elementos ativos;
- tema claro/escuro;
- editor de polígonos de região;
- atribuição Mapbox visível.

## Estilos

Padrões atuais:

```text
Claro: mapbox://styles/mapbox/streets-v12
Escuro: mapbox://styles/mapbox/dark-v11
```

Podem ser substituídos por estilos próprios do Mapbox Studio sem alteração de código.
