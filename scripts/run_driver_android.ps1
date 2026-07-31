$ErrorActionPreference = "Stop"
$AppPath = Join-Path (Split-Path -Parent $PSScriptRoot) "apps\driver_app"
Push-Location $AppPath
try {
  flutter clean
  flutter pub get
  flutter run
} finally {
  Pop-Location
}
