# Rider X — Migração completa para Mapbox

Esta entrega substitui a camada ativa de mapas do Rider X por uma arquitetura única baseada em Mapbox nos apps Cliente, Motorista e Painel Administrativo.

## O que foi migrado

- Flutter Cliente e Motorista: `mapbox_maps_flutter`.
- Painel React/Vite: `mapbox-gl`.
- Busca de locais: Mapbox Search Box API.
- Geocodificação direta e reversa: Mapbox Geocoding v6.
- Cálculo de rota: Mapbox Directions v5 com perfil `driving-traffic`.
- Polylines: geometria GeoJSON completa retornada pelo Mapbox.
- Navegação interna: câmera inclinada, heading, snapping da rota, manobra atual, próxima manobra, distância, duração e instruções faladas em português.
- Tema: estilos Mapbox independentes para claro e escuro.
- Mapa administrativo: frota online, corridas ativas e editor de polígonos de atendimento.

Não existe importação ativa de Google Maps ou MapLibre nos aplicativos, no painel ou nas Edge Functions de mapa.

## Configuração rápida

O token público informado já foi colocado nos arquivos `.env` dos três front-ends desta entrega. Para uma instalação limpa, configure:

```env
MAPBOX_ACCESS_TOKEN=pk.seu_token_publico
MAPBOX_STYLE_LIGHT=mapbox://styles/mapbox/streets-v12
MAPBOX_STYLE_DARK=mapbox://styles/mapbox/dark-v11
```

No painel, use os mesmos valores com prefixo Vite:

```env
VITE_MAPBOX_ACCESS_TOKEN=pk.seu_token_publico
VITE_MAPBOX_STYLE_LIGHT=mapbox://styles/mapbox/streets-v12
VITE_MAPBOX_STYLE_DARK=mapbox://styles/mapbox/dark-v11
```

As Edge Functions precisam do token no Supabase:

```powershell
npx supabase secrets set MAPBOX_ACCESS_TOKEN="pk.seu_token_publico"
npx supabase functions deploy route_directions
npx supabase functions deploy places_autocomplete
```

Ou execute:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\configure_mapbox.ps1 -DeployFunctions
```

## Executar os apps

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

O SDK Mapbox usado nesta entrega exige Dart 3.6 ou superior. Use o Flutter configurado no projeto com FVM quando necessário:

```powershell
fvm flutter pub get
fvm flutter run
```

## Painel administrativo

```powershell
cd apps\admin_panel
npm install
npm run build
npm run dev
```

## Arquivos centrais

- `apps/*/lib/widgets/mapbox_app_map_view.dart`: mapa, polylines, marcadores, animação e câmera.
- `apps/*/lib/core/maps/app_lat_lng.dart`: coordenada desacoplada de fornecedor.
- `apps/*/lib/services/location_service.dart`: integração com as Edge Functions Mapbox.
- `supabase/functions/route_directions/index.ts`: geocodificação, rota e manobras.
- `supabase/functions/places_autocomplete/index.ts`: suggest/retrieve do Search Box.
- `apps/admin_panel/src/views/operation/OperationPage.tsx`: mapa em tempo real.
- `apps/admin_panel/src/views/settings/RegionMapEditor.tsx`: desenho de regiões.

## Navegação nativa oficial

A navegação interna desta entrega funciona sobre Mapbox Maps + Directions, com UI do Rider X. O SDK oficial Mapbox Navigation para Android/iOS é um produto nativo separado e exige um token secreto com escopo `Downloads:Read` para baixar as dependências. Um token público `pk.` não concede esse acesso.

A integração nativa não foi adicionada ao Gradle/CocoaPods para não tornar o projeto impossível de compilar sem o token secreto. Veja `docs/MAPBOX_NATIVE_NAVIGATION.md` para a próxima camada opcional.

## Segurança

- O token `pk.` é público e pode ficar no front-end, mas deve ter restrições de URL/aplicativo no painel Mapbox.
- Nunca coloque token secreto `sk.` nos arquivos `.env` empacotados pelos apps.
- O token usado pelas Edge Functions deve ser definido em `supabase secrets`.
- Logo e atribuição Mapbox permanecem habilitados.
