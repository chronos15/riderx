# Mapbox Navigation SDK nativo

## Estado atual

A navegação oficial nativa está implementada no **Android do app Motorista** a
partir do Hotfix 10.39. A implementação fica isolada da lógica Flutter e é
aberta por um `MethodChannel`.

Consulte:

```text
docs/MAPBOX_NATIVE_NAVIGATION_ANDROID.md
```

## Token obrigatório de download

Além do token público `pk.*`, o build Android precisa de um token secreto `sk.*`
com escopo `Downloads:Read`. Ele autentica o repositório Maven da Mapbox e não
deve ser versionado nem incluído no aplicativo. O script também grava a chave
`SDK_REGISTRY_TOKEN`, exigida pelo plugin Flutter do Mapbox, com o mesmo valor
secreto apenas no arquivo global do Gradle.

Execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\configure_mapbox_native_android.ps1 `
  -DownloadsToken "sk.SEUTOKEN"
```

## Contrato Flutter/Android

```text
riderx/mapbox_native_navigation
  isAvailable()
  startNavigation(
    rideId,
    destinationName,
    destinationLat,
    destinationLng,
    originLat,
    originLng,
    originBearing,
    darkTheme,
    headingToPickup
  )
```

O iOS permanece com a navegação Flutter atual até a implementação nativa da
próxima etapa.
