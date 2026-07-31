param(
  [string]$Root = (Split-Path -Parent $PSScriptRoot),
  [switch]$RunFlutter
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
$kotlinRoot = Join-Path $driver 'android/app/src/main/kotlin'
$mainActivity = Join-Path $kotlinRoot 'com/insiders/riderxdriver/MainActivity.kt'
$nativeService = Join-Path $kotlinRoot 'com/insiders/riderxdriver/RiderXFirebaseMessagingService.kt'
$nativeNotification = Join-Path $kotlinRoot 'com/insiders/riderxdriver/RiderXRideOfferNotification.kt'
$manifest = Join-Path $driver 'android/app/src/main/AndroidManifest.xml'
$gradle = Join-Path $driver 'android/app/build.gradle.kts'
$notificationService = Join-Path $driver 'lib/services/notification_service.dart'
$controller = Join-Path $driver 'lib/controllers/driver_controller.dart'
$push = Join-Path $Root 'supabase/functions/_shared/push.ts'
$requestRide = Join-Path $Root 'supabase/functions/request_ride/index.ts'
$pubspec = Join-Path $driver 'pubspec.yaml'
$marker = Join-Path $Root 'HOTFIX_10_40_2_APPLIED.txt'

Assert-FileContains $marker 'Hotfix 10\.40\.2' 'Marcador do Hotfix 10.40.2'
Assert-FileContains $pubspec 'version:\s*1\.0\.18\+34' 'Versão do Motorista incrementada'
Assert-FileContains $mainActivity 'RIDE_OFFER_NOTIFICATION_CHANNEL' 'Bridge Android/Flutter na MainActivity'
Assert-FileContains $nativeService 'class RiderXFirebaseMessagingService' 'FirebaseMessagingService nativo'
Assert-FileContains $nativeNotification 'addAction\(0, "Aceitar"' 'Ação Aceitar na notificação'
Assert-FileContains $nativeNotification 'addAction\(0, "Recusar"' 'Ação Recusar na notificação'
Assert-FileContains $nativeNotification 'PRIORITY_MAX' 'Notificação heads-up com prioridade máxima'
Assert-FileContains $manifest 'RiderXFirebaseMessagingService' 'Service nativo registrado no Manifest'
Assert-FileContains $manifest 'tools:node="remove"' 'Service padrão substituído sem duplicidade'
Assert-FileContains $gradle 'removeLegacyDriverActivities' 'Gradle remove Activities legadas automaticamente'
Assert-FileContains $notificationService 'cancelOfferNotification' 'Flutter remove notificação após resposta'
Assert-FileContains $controller 'handleRideOfferNotification' 'Ações da notificação validadas pelo controller'
Assert-FileContains $push "message\.eventType === 'ride_offer_created'" 'Apenas ofertas reais usam FCM data-only'
Assert-FileContains $requestRide 'visible_duration_seconds' 'Payload inclui validade da chamada'

$legacyMainActivities = Get-ChildItem -Path $kotlinRoot -Recurse -Filter 'MainActivity.kt' |
  Where-Object { $_.FullName -ne $mainActivity }
if ($legacyMainActivities) {
  throw "MainActivity legada encontrada: $($legacyMainActivities.FullName -join ', ')"
}
Write-Host '[OK] Existe somente uma MainActivity no pacote final' -ForegroundColor Green

if ((Get-Content -Raw -LiteralPath $manifest) -match 'USE_FULL_SCREEN_INTENT') {
  throw 'O app não deve declarar USE_FULL_SCREEN_INTENT para ofertas de transporte.'
}
Write-Host '[OK] Sem permissão indevida de full-screen intent' -ForegroundColor Green

if ($RunFlutter) {
  Push-Location $driver
  try {
    & fvm flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'flutter pub get falhou.' }
    & fvm flutter analyze
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze falhou.' }
    & fvm flutter test
    if ($LASTEXITCODE -ne 0) { throw 'flutter test falhou.' }
  }
  finally {
    Pop-Location
  }
}

Write-Host ''
Write-Host 'Hotfix 10.40.2 validado estruturalmente.' -ForegroundColor Cyan
if (-not $RunFlutter) {
  Write-Host 'Use -RunFlutter para executar analyze e testes no seu ambiente.' -ForegroundColor Yellow
}
