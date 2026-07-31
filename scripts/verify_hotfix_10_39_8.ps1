$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Assert-FileExists([string]$RelativePath) {
  $Path = Join-Path $Root $RelativePath
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "Arquivo ausente: $RelativePath"
  }
}

function Assert-Contains([string]$RelativePath, [string]$Needle) {
  Assert-FileExists $RelativePath
  $Path = Join-Path $Root $RelativePath
  $Content = Get-Content -LiteralPath $Path -Raw
  if (-not $Content.Contains($Needle)) {
    throw "Marcador '$Needle' não encontrado em $RelativePath"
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

Assert-FileExists "HOTFIX_10_39_8_APPLIED.txt"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "10,1.05,14,1.20,18,1.42,22,1.62"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "NavigationStyles.NAVIGATION_NIGHT_STYLE"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "buildings3DController.setEnabled(is3D)"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "10,6.0,14,6.9,18,8.0,22,8.7"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "19.65"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "cameraDetachedByGesture"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "ALTERNATIVE_HINT_HIDE_DELAY_MS = 5000L"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "10,28,14,46,18,76,22,96"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "val primaryGeometry = routes.firstOrNull()"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXMap3DBuildingsController.kt" "FillExtrusionLayer"
Assert-Contains "apps/driver_app/android/app/src/main/res/values/styles.xml" "Theme.MaterialComponents.DayNight.NoActionBar"

Assert-Sha256 "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "AD49721667AD8DCDDE248A43B8A51DABE9A564E069217F44A13105C047DCE158"
Assert-Sha256 "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "31DF5D267537B65E6F78ECEA6AF722153467D43C9F73E2B12BC5D6CF5CE27DD4"
Assert-Sha256 "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXMap3DBuildingsController.kt" "DF3712A6598AE47BAA6098BB6C1C95CED0D0879E16077F13CBDC78230DEC5EAE"
Assert-Sha256 "apps/driver_app/android/app/src/main/res/values/styles.xml" "630EB8D45A6F16457228AB2DC3A890647D5F35ED3FF2FCCCB2D95C42140F6793"

Write-Host "Hotfix 10.39.8 aplicado corretamente." -ForegroundColor Green
