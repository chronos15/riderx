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

function Assert-FileNotContains {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Pattern,
    [Parameter(Mandatory = $true)][string]$Description
  )

  $content = Get-Content -Raw -LiteralPath $Path
  if ($content -match $Pattern) {
    throw "Falhou: ${Description} (${Path})"
  }

  Write-Host "[OK] ${Description}" -ForegroundColor Green
}

$driver = Join-Path $Root 'apps/driver_app'
$operation = Join-Path $driver 'lib/views/home/driver_operation_page.dart'
$mapView = Join-Path $driver 'lib/widgets/mapbox_app_map_view.dart'
$pubspec = Join-Path $driver 'pubspec.yaml'
$marker = Join-Path $Root 'HOTFIX_10_39_12_APPLIED.txt'

Assert-FileContains $marker 'Hotfix 10\.39\.12' 'Marcador do Hotfix 10.39.12'
Assert-FileContains $pubspec 'version:\s*1\.0\.14\+30' 'Versão do app motorista incrementada'
Assert-FileContains $operation 'class _NavigationActionButton' 'Componente dos controles de navegação localizado'
Assert-FileContains $operation 'shape:\s*RoundedRectangleBorder\([\s\S]*?borderRadius:\s*BorderRadius\.circular\(18\)' 'Geometria do Material mantida no shape'
Assert-FileNotContains $operation 'color:\s*isDark\s*\?\s*const Color\(0xEC161A20\)\s*:\s*const Color\(0xF7FFFFFF\),\s*borderRadius:\s*BorderRadius\.circular\(18\),\s*elevation:' 'Material não combina borderRadius direto com shape'
Assert-FileContains $operation "label:\s*is3D\s*\?\s*'2D'\s*:\s*'3D'" 'Controle 2D/3D permanece presente'
Assert-FileContains $operation "tooltip:\s*navigationCameraMode\s*\?\s*'Alternar para Top View'" 'Controle NAV/TOP permanece presente'
Assert-FileContains $mapView '_hideNavigationTrafficLayers\(map\)' 'Remoção das linhas verdes permanece ativa'
Assert-FileContains $mapView "lineColor:\s*0xFF2679FF" 'Polyline principal azul permanece ativa'

Write-Host ''
Write-Host 'Hotfix 10.39.12 validado estruturalmente.' -ForegroundColor Cyan
Write-Host 'Execute também flutter analyze e o teste em dispositivo.' -ForegroundColor Yellow
