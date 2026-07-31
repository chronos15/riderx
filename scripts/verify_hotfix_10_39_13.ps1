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
$mapView = Join-Path $driver 'lib/widgets/mapbox_app_map_view.dart'
$operation = Join-Path $driver 'lib/views/home/driver_operation_page.dart'
$nativeNav = Join-Path $driver 'android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt'
$pubspec = Join-Path $driver 'pubspec.yaml'
$marker = Join-Path $Root 'HOTFIX_10_39_13_APPLIED.txt'

Assert-FileContains $marker 'Hotfix 10\.39\.13' 'Marcador do Hotfix 10.39.13'
Assert-FileContains $pubspec 'version:\s*1\.0\.15\+31' 'Versão do app motorista incrementada'
Assert-FileContains $mapView '_routeOverlayAnchorLayerId\(map\)' 'Âncora de rota acima das camadas físicas'
Assert-FileContains $mapView 'lastPhysicalLayerIndex' 'Varredura completa da pilha de layers'
Assert-FileContains $mapView 'widget\.navigationMode \? 29\.0 : 19\.0' 'Contorno principal reduzido'
Assert-FileContains $mapView 'widget\.navigationMode \? 19\.5 : 13\.0' 'Polyline azul principal reduzida'
Assert-FileContains $mapView '0xFF3F4A58' 'Alternativa de alto contraste no tema claro'
Assert-FileContains $mapView '0xFFE2E8F0' 'Alternativa de alto contraste no tema escuro'
Assert-FileContains $mapView '_hideNavigationTrafficLayers\(map\)' 'Linhas verdes de tráfego continuam ocultas'
Assert-FileContains $mapView 'lineColor:\s*0xFF2679FF' 'Polyline principal continua azul'
Assert-FileContains $nativeNav 'RouteLineColorResources\.Builder\(\)' 'Cores nativas personalizadas'
Assert-FileContains $nativeNav 'alternativeRouteDefaultColor\(alternativeRouteColor\)' 'Contraste nativo das alternativas'
Assert-FileContains $nativeNav '10,18,14,28,18,42,22,54' 'Escala nativa do casing reduzida'
Assert-FileContains $operation "label:\s*is3D\s*\?\s*'2D'\s*:\s*'3D'" 'Controle 2D/3D permanece presente'
Assert-FileContains $operation "tooltip:\s*navigationCameraMode\s*\?\s*'Alternar para Top View'" 'Controle NAV/TOP permanece presente'

Write-Host ''
Write-Host 'Hotfix 10.39.13 validado estruturalmente.' -ForegroundColor Cyan
Write-Host 'Execute também flutter analyze e o teste visual em dispositivo.' -ForegroundColor Yellow
