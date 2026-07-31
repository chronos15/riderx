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

  if (-not (Test-Path $Path)) {
    throw "Arquivo ausente: $Path"
  }

  $content = Get-Content -Raw -LiteralPath $Path
  if ($content -notmatch $Pattern) {
    throw "Falhou: $Description ($Path)"
  }

  Write-Host "[OK] $Description" -ForegroundColor Green
}

$driver = Join-Path $Root 'apps/driver_app'
$operation = Join-Path $driver 'lib/views/home/driver_operation_page.dart'
$mapView = Join-Path $driver 'lib/widgets/mapbox_app_map_view.dart'
$appMapView = Join-Path $driver 'lib/widgets/app_map_view.dart'
$appEnv = Join-Path $driver 'lib/core/config/app_env.dart'
$pubspec = Join-Path $driver 'pubspec.yaml'
$marker = Join-Path $Root 'HOTFIX_10_39_10_APPLIED.txt'

if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) {
  throw "Marcador ausente: $marker"
}
Write-Host '[OK] Marcador do Hotfix 10.39.10' -ForegroundColor Green

Assert-FileContains $pubspec 'version:\s*1\.0\.13\+28' 'Versão do app motorista incrementada'
Assert-FileContains $operation '_navigationFollowing\s*=\s*true' 'Acompanhamento separado de NAV/TOP'
Assert-FileContains $operation 'showRecenter:\s*!_navigationFollowing' 'Recentrar aparece somente após soltar a câmera'
Assert-FileContains $operation 'Timer\(const Duration\(seconds:\s*5\)' 'Dica de rota expira em cinco segundos'
Assert-FileContains $operation '19\.65\s*:\s*19\.45' 'Zoom próximo por orientação aplicado na corrida'
Assert-FileContains $operation 'useNavigationStyle:\s*map\.hasActiveRide' 'Tema de navegação aplicado ao fluxo Flutter da corrida'
Assert-FileContains $mapView 'onScrollListener:' 'Pan do mapa interrompe acompanhamento automático'
Assert-FileContains $mapView 'onZoomListener:' 'Zoom manual interrompe acompanhamento automático'
Assert-FileContains $mapView 'return widget\.navigationMode \? 60 : 45' 'Pitch NAV 3D de sessenta graus aplicado'
Assert-FileContains $mapView '_routeSignatureFor\(oldWidget\)' 'Atualização do veículo não redesenha a rota'
Assert-FileContains $mapView 'createPolylineAnnotationManager[\s\S]*createMulti\(annotations\)[\s\S]*removeAnnotationManager\(previousManager\)' 'Troca atômica mantém rota antiga até a nova ficar pronta'
Assert-FileContains $mapView 'widget\.useNavigationStyle && previousManager != null\) return' 'Lista vazia transitória não limpa a rota ativa'
Assert-FileContains $mapView 'widget\.navigationMode \? 38 : 24' 'Contorno principal ampliado no mapa Flutter'
Assert-FileContains $mapView 'widget\.navigationMode \? 26 : 16' 'Linha azul principal ampliada no mapa Flutter'
Assert-FileContains $mapView 'return widget\.navigationMode \? \.60 : \.42' 'Seta maior somente na corrida ativa'
Assert-FileContains $mapView 'return widget\.navigationMode \? \.13 : \.10' 'Seta compacta preservada no Free Drive Flutter'
Assert-FileContains $mapView 'FillExtrusionLayer' 'Edifícios 3D reais mantidos no mapa Flutter'
Assert-FileContains $appEnv 'navigation-day-v1' 'Estilo claro de navegação configurado'
Assert-FileContains $appEnv 'navigation-night-v1' 'Estilo escuro de navegação configurado'
Assert-FileContains $appMapView 'styleMode = useNavigationStyle' 'Troca de estilo recria o mapa corretamente'

Write-Host ''
Write-Host 'Hotfix 10.39.10 validado estruturalmente.' -ForegroundColor Cyan
Write-Host 'Execute também flutter analyze e flutter test no seu ambiente Flutter.' -ForegroundColor Yellow
