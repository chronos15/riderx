$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Assert-FileExists([string]$RelativePath) {
  $Path = Join-Path $Root $RelativePath
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "Arquivo ausente: $RelativePath"
  }
}

function Get-ProjectContent([string]$RelativePath) {
  Assert-FileExists $RelativePath
  return Get-Content -LiteralPath (Join-Path $Root $RelativePath) -Raw
}

function Assert-Contains([string]$RelativePath, [string]$Needle) {
  $Content = Get-ProjectContent $RelativePath
  if (-not $Content.Contains($Needle)) {
    throw "Marcador '$Needle' nao encontrado em $RelativePath"
  }
}

function Assert-NotRegex([string]$RelativePath, [string]$Pattern, [string]$Message) {
  $Content = Get-ProjectContent $RelativePath
  if ($Content -match $Pattern) {
    throw "$Message ($RelativePath)"
  }
}

function Assert-Order(
  [string]$RelativePath,
  [string]$FirstNeedle,
  [string]$SecondNeedle
) {
  $Content = Get-ProjectContent $RelativePath
  $First = $Content.IndexOf($FirstNeedle)
  $Second = $Content.IndexOf($SecondNeedle)
  if ($First -lt 0 -or $Second -lt 0 -or $First -ge $Second) {
    throw "Ordem invalida em ${RelativePath}: '$FirstNeedle' deve aparecer antes de '$SecondNeedle'"
  }
}

function Assert-Sha256([string]$RelativePath, [string]$ExpectedHash) {
  Assert-FileExists $RelativePath
  $Path = Join-Path $Root $RelativePath
  $ActualHash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
  if ($ActualHash -ne $ExpectedHash.ToUpperInvariant()) {
    throw "Hash diferente em $RelativePath. Esperado: $ExpectedHash. Atual: $ActualHash"
  }
}

$Controller = "apps/driver_app/lib/controllers/driver_controller.dart"
$Operation = "apps/driver_app/lib/views/home/driver_operation_page.dart"
$Navigation = "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt"
$Buildings = "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXMap3DBuildingsController.kt"
$MainActivity = "apps/driver_app/android/app/src/main/kotlin/com/example/uber_driver_app/MainActivity.kt"
$Manifest = "apps/driver_app/android/app/src/main/AndroidManifest.xml"

Assert-FileExists "HOTFIX_10_39_9_APPLIED.txt"
Assert-FileExists "RELATORIO_VALIDACAO_MAPBOX_NATIVE_ANDROID_HOTFIX_10_39_9.md"

# Fluxo real: corrida restaurada -> evento pendente -> MethodChannel -> Activity nativa.
Assert-Contains $Controller "final shouldResumeNativeNavigation = previousRide == null"
Assert-Contains $Controller "['accepted', 'driver_arriving', 'in_progress']"
Assert-Contains $Controller "_pendingAutomaticNavigationRideId = restoredRide.id"
Assert-Order $Operation "if (!preference.autoOpen)" "if (!controller.consumePendingAutomaticNavigation(rideId)) return;"
Assert-Contains $MainActivity '"startNavigation" -> startNativeNavigation(call, result, freeDrive = false)'
Assert-Contains $MainActivity "RiderXNavigationActivity::class.java"
Assert-Contains $Manifest 'android:name=".RiderXNavigationActivity"'

# Navegacao ativa: estilo pronto, camera inicial, route line e gesto manual.
Assert-Contains $Navigation "private var mapStyleReady = false"
Assert-Contains $Navigation "routesWaitingForStyle"
Assert-Contains $Navigation "routeLineView.initializeLayers(style)"
Assert-Order $Navigation "routeLineView.initializeLayers(style)" "mapStyleReady = true"
Assert-Contains $Navigation "CameraOptions.Builder()"
Assert-Contains $Navigation "private fun activeFollowingZoom(): Double"
Assert-Contains $Navigation "19.65"
Assert-Contains $Navigation "19.45"
Assert-Contains $Navigation "navigationCamera.requestNavigationCameraToIdle()"
Assert-Contains $Navigation "if (cameraDetachedByGesture)"
Assert-Contains $Navigation "ALTERNATIVE_HINT_HIDE_DELAY_MS = 5000L"
Assert-NotRegex $Navigation '(?s)viewportDataSource\.evaluate\(\)\s*binding\.routeAlternativeHint\.visibility\s*=\s*View\.GONE\s*\n\s*val newPrimaryId' "A dica de rota alternativa ainda esta sendo ocultada pelo RoutesObserver"

# Ajustes visuais solicitados no 10.39.8 continuam presentes.
Assert-Contains $Navigation "10,6.0,14,6.9,18,8.0,22,8.7"
Assert-Contains $Navigation "10,28,14,46,18,76,22,96"
Assert-Contains $Navigation "10,22,14,38,18,64,22,82"
Assert-Contains $Navigation ".vanishingRouteLineEnabled(false)"
Assert-Contains $Navigation "val primaryGeometry = routes.firstOrNull()"

# Edificios 3D recriados quando a instancia de Style muda.
Assert-Contains $Buildings "private var boundStyle: Style? = null"
Assert-Contains $Buildings "if (boundStyle !== style)"
Assert-Contains $Buildings "FillExtrusionLayer"

Assert-Sha256 $Controller "B91C8626B679068D732EDD247D50E4D3A50F6C26ABD5C2BD9715B8D13F863CF5"
Assert-Sha256 $Operation "9D9110EB0997A7661515C106C9750F65E41AB6044DD56A4EDAEA804B25578867"
Assert-Sha256 $Navigation "1CFB0C07349109699F21FA97D7A5000B558BA2A41153B829B93DF0EE97E7A1D5"
Assert-Sha256 $Buildings "52EC6EC7F8383390EEB9399934B8E0638AD5CE0CA42CB17DAF21BAC633A162A4"

Write-Host "Hotfix 10.39.9 aplicado corretamente." -ForegroundColor Green
