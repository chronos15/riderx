# Rider X — Hotfix 10.39.4

## Escopo

Este hotfix altera apenas:

- a Activity nativa de navegação Android do app Motorista;
- os recursos visuais dessa Activity;
- a Edge Function de pesquisa de origem/destino usada pelo app Cliente.

Não há alterações em banco, pagamentos, estados da corrida, painel administrativo ou regras de negócio.

## Navegação Android

- puck oficial `mapbox_navigation_puck_icon` do Navigation SDK;
- escala do puck ampliada entre 1.75 e 2.55 conforme o zoom;
- bearing pelo `PuckBearing.COURSE` usando o rumo do deslocamento/map matching;
- route line não é mais redesenhada em toda atualização de GPS;
- vanishing route line desativada para manter a polyline visualmente estável;
- atualização completa da linha somente quando a geometria da rota muda;
- renderização anterior preservada enquanto uma nova rota/reroute é preparada;
- solicitações de render antigas são canceladas e descartadas;
- atualização de alternativas ajustada para intervalo de 5 minutos;
- banner nativo de manobra com identidade azul Rider X;
- painel nativo de progresso/ETA;
- `MapboxSpeedInfoView` ampliado para mostrar velocidade atual e limite da via quando houver dados Mapbox.

## Pesquisa de endereço no Cliente

A Edge Function `places_autocomplete` agora combina:

1. Mapbox Search Box para POIs e nomes conhecidos;
2. Mapbox Geocoding v6 para rua, número, bairro e cidade no Brasil.

Quando a consulta contém número, os resultados de endereço do Geocoding v6 têm prioridade. As duas listas são mescladas e deduplicadas. Resultados do Geocoding já retornam latitude/longitude, portanto a seleção é imediata e não depende do endpoint `/retrieve`.

## Publicação

```powershell
npx supabase functions deploy places_autocomplete
```

Depois, no app Motorista:

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```
