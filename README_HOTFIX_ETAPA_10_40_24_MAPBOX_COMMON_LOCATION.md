# RiderX Hotfix 10.40.24 — Mapbox Common Location

Este hotfix corrige a falha de compilação introduzida no filtro de fluidez da navegação do Motorista.

## Causa

O `LocationMatcherResult.enhancedLocation` do Navigation SDK é do tipo:

```kotlin
com.mapbox.common.location.Location
```

O bloco anterior utilizava APIs de `android.location.Location`:

- `elapsedRealtimeNanos`
- construtor de cópia `Location(outroLocation)`
- `distanceTo`
- `accuracy`
- `hasBearing()`

Essas APIs não existem no tipo Common Location utilizado pelo Mapbox 3.27.0.

## Correção

- Ordenação dos fixes por `Location.timestamp`.
- Cópia segura por `toBuilder().build()`.
- Velocidade, bearing e precisão tratados como valores anuláveis.
- Precisão horizontal obtida por `horizontalAccuracy`.
- Distância calculada com `android.location.Location.distanceBetween(...)`, usando apenas latitude e longitude.
- Bearing anterior preservado por `toBuilder().bearing(...).build()` quando o veículo está parado.
- Live Nav., puck 3D, Mapbox Standard, Active Guidance e reroute nativo permanecem ativos.
- Nenhuma regra Flutter, Supabase, corrida ou pagamento foi alterada.

## Versão

```text
Motorista: 1.0.37+53
```

## Execução

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_24_mapbox_common_location.ps1 `
  -Action run
```

## Validação

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_24_mapbox_common_location.ps1 `
  -Action validate
```

Não requer `supabase db push` nem publicação de Edge Functions.
