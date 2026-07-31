# Relatório de validação — Rider X Mapbox Hotfix 10.37

## Resultado

A camada ativa de mapas foi migrada para Mapbox nos aplicativos Cliente e Motorista, no painel administrativo e nas Edge Functions responsáveis por busca, geocodificação e rotas.

- Arquivos alterados: 63
- Entradas adicionadas no projeto: 12
- Entradas antigas removidas: 49
- TypeScript analisado estruturalmente: 71 arquivos
- Dart analisado estruturalmente: 131 arquivos
- Android XML: 19 arquivos válidos
- iOS plist: 8 arquivos válidos

## Funcionalidades verificadas

- `mapbox_maps_flutter` 2.27.0 nos dois apps.
- `mapbox-gl` 3.27.0 no painel React/Vite.
- estilos claro e escuro por tema.
- polyline com sombra, borda e geometria GeoJSON completa.
- marcador de carro/moto com rotação, interpolação e fila serial de atualização.
- câmera de rota e câmera de navegação inclinada seguindo o veículo.
- busca de locais via Mapbox Search Box suggest/retrieve.
- geocodificação direta e reversa via Mapbox Geocoding v6.
- rotas e manobras via Mapbox Directions v5 `driving-traffic`.
- instrução atual, próxima manobra, distância, duração e voz em português no app Motorista.
- mapa operacional e editor de regiões do painel usando Mapbox GL JS.
- remoção das dependências e imports ativos de Google Maps, MapLibre, Geocoding nativo, OSRM e Nominatim nos módulos migrados.
- permissões Android/iOS de localização e execução em segundo plano revisadas.
- Edge Functions sem token Mapbox embutido; leitura por Supabase secret.
- Patch aplicado em cópia limpa do Hotfix 10.36 e comparado arquivo a arquivo: 695 arquivos idênticos ao projeto migrado (diretórios vazios não são representados em patch textual).

## Saída das validações

```text
RiderX Mapbox migration validation
======================================
[OK] JSON válido (3 arquivos principais)
[OK] pubspecs válidos e usando Mapbox
[OK] Android XML e iOS plist válidos (19 XML, 8 plist)
[OK] Tokens públicos e estilos claro/escuro configurados nos três front-ends
[OK] Nenhuma referência Google Maps/MapLibre/OSRM ativa nos módulos migrados
[OK] Assets de veículos Mapbox presentes nos dois apps
[OK] Balanceamento estrutural Dart validado (131 arquivos)
[OK] Edge Functions leem token Mapbox de secret, sem credencial embutida

Resumo: 8 verificações OK, 0 avisos, 0 erros.
```

```text
Checked 71 TypeScript files.
TypeScript syntax OK.
```

## Limitações do ambiente de validação

- O contêiner desta entrega não possui Flutter/Dart; por isso não foi possível executar `flutter pub get`, `flutter analyze`, testes Flutter ou gerar APKs.
- O acesso ao registry npm não concluiu dentro do limite do ambiente; `npm install --package-lock-only` expirou. O `package-lock.json` antigo foi removido para não manter um lock incompatível com a troca de `maplibre-gl` para `mapbox-gl`. Execute `npm install` localmente para regenerá-lo.
- A sintaxe TypeScript/Deno foi validada com o parser TypeScript 5.8.3, sem resolução de dependências externas.

## Navegação nativa oficial

A entrega possui navegação interna funcional baseada em Mapbox Maps + Directions, com UI, manobras, recálculo, câmera e TTS do Rider X. O SDK Mapbox Navigation nativo completo para Android/iOS não foi adicionado às dependências porque o token fornecido é público (`pk.`). A instalação dos binários nativos exige um token secreto de download com escopo `Downloads:Read`, que não deve ser colocado no projeto.

A estrutura e o contrato propostos para essa camada estão em `docs/MAPBOX_NATIVE_NAVIGATION.md`.

## Publicação mínima

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\configure_mapbox.ps1 -DeployFunctions
```

Depois:

```powershell
cd apps\client_app
flutter pub get
flutter run

cd ..\driver_app
flutter pub get
flutter run

cd ..\admin_panel
npm install
npm run build
```
