# Relatório de validação — Rider X Hotfix 10.38

## Resultado

A estrutura do hotfix foi validada com sucesso nos recursos disponíveis neste ambiente.

## Verificações executadas

- **135 arquivos Dart:** scanner léxico de strings, comentários e balanceamento de `()`, `[]` e `{}`.
- **74 arquivos TypeScript/TSX:** transpilação sintática com TypeScript, ignorando apenas arquivos de declaração `.d.ts`.
- **24 arquivos XML:** leitura estrutural concluída.
- **15 arquivos plist:** leitura estrutural concluída.
- **2 novos assets PNG:** assinatura, IHDR e dimensões validados em `256 × 256`.
- **2 arquivos `pubspec.yaml`:** YAML válido.
- Busca por imports ativos de `google_maps_flutter` e `maplibre_gl` nos apps: nenhuma ocorrência.
- Conferência das ligações entre UI, controller, Mapbox view e Edge Function para rotas alternativas.

## Recursos conferidos

- Navegação orientada pelo bearing da rota.
- Top view com norte para cima.
- Modo 2D com `pitch = 0`.
- Modo 3D com câmera inclinada e edifícios extrudados quando disponíveis no estilo.
- Seta animada como marcador principal.
- Rota principal azul e rotas alternativas cinza.
- Seleção de alternativa por toque e troca imediata da rota ativa.
- Banner de manobra e próxima instrução.
- ETA, distância restante, velocidade atual e limite por segmento.
- Cliente acompanhando o motorista em top view.

## Limitação do ambiente

O SDK Flutter/Dart não está instalado nesta sessão. Portanto, não foi possível executar `flutter analyze`, testes Flutter, Gradle ou gerar APKs. A compilação final deve ser confirmada no ambiente local com:

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

A Edge Function alterada deve ser publicada:

```powershell
npx supabase functions deploy route_directions
```
