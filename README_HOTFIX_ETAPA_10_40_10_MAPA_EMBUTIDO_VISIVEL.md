# RiderX Hotfix 10.40.10 — mapa embutido visível

## Problema

Depois de aceitar uma corrida, a área do Mapbox embutida na tela Flutter ficava
escura ou completamente vazia, embora o Free Drive em Activity funcionasse.

## Causa

O Free Drive direto usa uma `MapView` em uma Activity Android. Já a corrida usa a
mesma `MapView` dentro de uma `AndroidView` Flutter. O renderer padrão do Mapbox é
um `SurfaceView`, que pode ficar atrás da composição Flutter e resultar em um
quadro preto. O estilo também era iniciado antes de o View estar anexado.

## Correção

- `MapView` embutida passa a usar `MapInitOptions(textureView = true)`.
- O estilo automático foi desativado com `styleUri = null`, evitando disputa com
  os estilos Navigation Day/Night.
- Renderer e estilo são configurados somente depois que a PlatformView está
  anexada à janela.
- O Flutter recebe `mapLoading`, `mapReady` e `mapError`.
- Enquanto o estilo carrega, há um estado visual claro; não aparece uma tela preta.
- Se o estilo noturno não concluir, o app tenta o estilo diurno do Free Drive.
- Mantidos puck nativo, polyline, NAV/TOP, 2D/3D, câmera e UI Flutter existente.

## Android

Também foram aplicados os requisitos já indicados pelo Gradle:

- NDK `27.0.12077973`.
- `minSdk = 24`, exigido pela versão atual do `flutter_tts`.

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_10_embedded_map_render.ps1 `
  -Action run
```

Caso apareça `Invalid kernel binary format version`:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_10_embedded_map_render.ps1 `
  -Action run `
  -RepairFvm
```

Não há migration ou Edge Function para publicar.
