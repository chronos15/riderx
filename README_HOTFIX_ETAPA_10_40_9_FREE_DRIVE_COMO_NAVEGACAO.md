# RiderX Hotfix 10.40.9 — Free Drive como navegação principal

## Objetivo

Usar o mesmo motor visual e de localização do Free Drive dentro da tela
principal da corrida, sem abrir uma segunda Activity e sem substituir a UI
Flutter já aprovada.

## Arquitetura aplicada

- O mapa da corrida é um `PlatformView` Android nativo.
- A superfície usa `MapView`, `NavigationLocationProvider`, localização
  aprimorada/map matched e `NavigationCamera`, iguais ao Free Drive.
- A UI continua Flutter por cima do mapa:
  - banner de manobra;
  - painel de velocidade;
  - NAV/TOP;
  - 2D/3D;
  - voz;
  - recentralização;
  - bottom sheet e ações da corrida.
- A antiga `RiderXNavigationActivity` não é aberta pelo fluxo interno.
- O Free Drive separado continua disponível no menu quando não há corrida.

## Fluidez e atraso de localização

- Solicitação nativa de localização: 400 ms.
- Intervalo mínimo: 250 ms.
- Transição do puck: 220 ms.
- Transição do bearing: 160 ms.
- Transição de câmera NAV/TOP: 320 ms.

Isso remove a combinação anterior de atualização em torno de 1 segundo com
animação de puck também próxima de 1 segundo, que deixava a seta no meio da
esquina antes de acompanhar o veículo.

## Câmera

A navegação herda os valores aprovados do Free Drive:

- NAV retrato: 18.65;
- NAV paisagem: 18.85;
- TOP: 16.65;
- 3D NAV: pitch 60°;
- 3D TOP: pitch 38°;
- 2D: pitch 0°.

## Rota

- Polyline principal azul nativa.
- Casing escuro discreto.
- Alternativas cinza com seleção por toque.
- A rota só é reconstruída quando a geometria muda.
- O gerenciador novo é publicado antes de remover o anterior, evitando frame
  vazio/piscar.

## Versão

`driver_app`: `1.0.25+41`

## Execução

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_9_free_drive_navigation.ps1 `
  -Action run
```

Não requer `supabase db push` nem deploy de Edge Functions.
