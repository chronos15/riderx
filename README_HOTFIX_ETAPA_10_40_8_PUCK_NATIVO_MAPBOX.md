# RiderX — Hotfix 10.40.8

## Seta oficial do Mapbox no mapa principal

Este hotfix remove a seta desenhada pelo arquivo `assets/vehicles/navigation_arrow.png` e passa a usar exclusivamente o `Location Component` nativo do Mapbox no mapa principal da corrida.

## Comportamento

Durante a corrida:

- o mapa ativa `DefaultLocationPuck2D`;
- somente a `bearingImage` interna do SDK é exibida;
- orientação usa `PuckBearing.COURSE`;
- não existe `PointAnnotation` sobreposta para representar a seta;
- não existe PNG RiderX usado como puck;
- o tamanho continua reduzido por expressão de zoom;
- UI Flutter antiga, NAV/TOP, 2D/3D, polyline, voz e bottom sheet permanecem iguais.

Fora da corrida, o mapa comum continua mostrando o ícone do veículo (carro ou moto), sem usar uma seta de navegação customizada.

## Escala do puck

```text
zoom 10: 0.38
zoom 14: 0.45
zoom 18: 0.54
zoom 22: 0.62
```

## Arquivo removido

```text
apps/driver_app/assets/vehicles/navigation_arrow.png
```

O script do hotfix também remove esse arquivo de instalações onde patches anteriores o tenham deixado.

## Versão

```text
Motorista: 1.0.24+40
```

## Executar

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_8_native_mapbox_puck.ps1 `
  -Action run
```

## Validar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_8_native_mapbox_puck.ps1 `
  -Action validate
```

Não há migration, alteração no Supabase ou Edge Function neste hotfix.
