# RiderX Hotfix 10.40.14 — Mapbox Light e Dark

## Objetivo

Substituir os estilos `navigation-day-v1` e `navigation-night-v1` pelos estilos
visuais solicitados:

- claro: `mapbox://styles/mapbox/light-v11`;
- escuro: `mapbox://styles/mapbox/dark-v11`.

## Onde foi aplicado

### Motorista

- Free Drive nativo;
- mapa nativo embutido durante a corrida;
- Activity nativa de navegação;
- mapa Flutter/fallback;
- valores padrão e variáveis `.env` de navegação.

### Cliente

- mapa principal;
- acompanhamento da chegada do motorista;
- corrida em andamento;
- valores padrão de tema do mapa.

## Observações

Os estilos Light/Dark são estilos clássicos do Mapbox. Eles continuam disponíveis,
mas não recebem a mesma evolução do estilo Mapbox Standard. Foram usados porque
correspondem exatamente ao visual solicitado e mantêm a polyline/markers do RiderX
com maior destaque.

O modo 3D continua sendo fornecido pela camada de extrusão própria do RiderX.

## Executar

Motorista:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_14_mapbox_light_dark_styles.ps1 `
  -App driver `
  -Action run
```

Cliente:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_14_mapbox_light_dark_styles.ps1 `
  -App client `
  -Action run
```

Não há alterações no Supabase.
