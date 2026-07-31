# RiderX Hotfix 10.40.29 — Native Navigation Final

## Aplicação do patch

O ZIP de patch mantém a estrutura relativa da raiz do RiderX. Extraia-o sobre a raiz do projeto:

```powershell
$Projeto = "C:\Users\Dev_\Documents\fluuter_ui_2"
Expand-Archive `
  -Path .\RiderX_Patch_Hotfix_10_40_29_Native_Navigation_Final.zip `
  -DestinationPath $Projeto `
  -Force
```

## Validação, banco e APK

```powershell
cd C:\Users\Dev_\Documents\fluuter_ui_2
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_29_native_navigation.ps1 `
  -Action apk `
  -DeployDatabase
```

Para executar diretamente no aparelho:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_29_native_navigation.ps1 `
  -Action run `
  -DeployDatabase
```

## Logs de navegação

```powershell
adb logcat -c
adb logcat -s RiderXNavMetrics flutter
```

Procure também por:

```text
RiderXFlutterNavMetrics
```

## Ordem obrigatória

1. Instalar Android NDK `28.2.13676358`.
2. Extrair o patch.
3. Publicar a migração Supabase 034.
4. Executar análise e build.
5. Testar em aparelho real com a matriz em `docs/HOTFIX_10_40_29_TEST_REPORT.md`.
