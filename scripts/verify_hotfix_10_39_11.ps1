param(
  [string]$Root = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'

function Assert-FileContains {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Pattern,
    [Parameter(Mandatory = $true)][string]$Description
  )

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "Arquivo ausente: ${Path}"
  }

  $content = Get-Content -Raw -LiteralPath $Path
  if ($content -notmatch $Pattern) {
    throw "Falhou: ${Description} (${Path})"
  }

  Write-Host "[OK] ${Description}" -ForegroundColor Green
}

$driver = Join-Path $Root 'apps/driver_app'
$operation = Join-Path $driver 'lib/views/home/driver_operation_page.dart'
$mapView = Join-Path $driver 'lib/widgets/mapbox_app_map_view.dart'
$nativeNavigation = Join-Path $driver 'android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt'
$pubspec = Join-Path $driver 'pubspec.yaml'
$marker = Join-Path $Root 'HOTFIX_10_39_11_APPLIED.txt'

Assert-FileContains $marker 'Hotfix 10\.39\.11' 'Marcador do Hotfix 10.39.11'
Assert-FileContains $pubspec 'version:\s*1\.0\.14\+29' 'Versão do app motorista incrementada'
Assert-FileContains $operation 'color:\s*isDark\s*\?\s*const Color\(0xEC161A20\)\s*:\s*const Color\(0xF7FFFFFF\)' 'Painel de velocidade respeita tema claro'
Assert-FileContains $operation 'final foreground = isDark \? Colors\.white : AppTheme\.ink' 'Controles usam contraste por tema'
Assert-FileContains $operation 'color:\s*isDark\s*\?\s*const Color\(0xFF171A1F\)\s*:\s*Colors\.white' 'Card de ETA fica claro no tema claro'
Assert-FileContains $operation 'side:\s*BorderSide\(color:\s*AppTheme\.borderColor\(context\)\)' 'Botões laterais recebem borda temática'
Assert-FileContains $mapView '_hideNavigationTrafficLayers\(map\)' 'Camadas de tráfego são ocultadas após carregar o estilo'
Assert-FileContains $mapView "setStyleLayerProperty\(id, 'visibility', 'none'\)" 'Visibilidade das linhas verdes é desativada'
Assert-FileContains $mapView "id\.startsWith\('riderx-'\)" 'Camadas próprias do RiderX são preservadas'
Assert-FileContains $mapView "lineColor:\s*0xFF2679FF" 'Polyline azul principal permanece ativa'
Assert-FileContains $nativeNavigation 'routeLineView\.hideTraffic\(style\)' 'Tráfego da route line nativa é ocultado'
Assert-FileContains $nativeNavigation 'style\.styleLayers' 'Camadas de tráfego do estilo nativo são examinadas'
Assert-FileContains $nativeNavigation 'Value\("none"\)' 'Camadas nativas identificadas são escondidas'

Write-Host ''
Write-Host 'Hotfix 10.39.11 validado estruturalmente.' -ForegroundColor Cyan
Write-Host 'Execute também flutter analyze e o teste em dispositivo.' -ForegroundColor Yellow
