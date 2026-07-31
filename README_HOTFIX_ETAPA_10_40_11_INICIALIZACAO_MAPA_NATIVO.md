# RiderX Hotfix 10.40.11 — inicialização do mapa nativo

## Problema

Ao aceitar uma corrida, a interface permanecia em **Carregando navegação...** e o
mapa nunca ficava disponível.

## Causa confirmada pelo log

A `PlatformView` falhava ainda no construtor com:

```text
kotlin.UninitializedPropertyAccessException:
lateinit property buildings3DController has not been initialized
```

`applyArguments()` era executado antes da criação de
`RiderXMap3DBuildingsController`. A exceção cancelava a criação da View nativa;
por isso nenhum evento `mapReady` podia chegar ao Flutter.

## Correção

- `buildings3DController` não usa mais `lateinit`.
- Os argumentos iniciais são lidos antes da criação dos controllers.
- Atualizações de câmera, padding e 3D só começam após a `MapView` estar anexada.
- Acesso ao controller 3D ficou protegido em criação, troca de tema e descarte.
- O Flutter possui watchdog de 20 segundos para nunca exibir loading infinito.
- `LaunchTheme` e `NormalTheme` agora descendem de Material Components/AppCompat,
  corrigindo os avisos dos plugins de bússola, logo e atribuição do Mapbox.

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_11_native_map_initialization.ps1 `
  -Action run
```

Para validar a estrutura sem compilar:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_11_native_map_initialization.ps1 `
  -Action validate
```

Para APK debug:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_11_native_map_initialization.ps1 `
  -Action apk-debug
```

Não há migration nem Edge Function para publicar.
