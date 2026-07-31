param(
  [ValidateSet("analyze", "test", "validate", "run", "apk")]
  [string]$Action = "validate"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root "apps\driver_app"

switch ($Action) {
  "validate" {
    python (Join-Path $PSScriptRoot "validate_navigation_architecture_10_33.py")
  }
  "analyze" {
    Push-Location $App
    try {
      flutter pub get
      flutter analyze
    } finally {
      Pop-Location
    }
  }
  "test" {
    Push-Location $App
    try {
      flutter pub get
      flutter test .\test\live_route_tracker_test.dart
    } finally {
      Pop-Location
    }
  }
  "run" {
    Push-Location $App
    try {
      flutter clean
      flutter pub get
      flutter run
    } finally {
      Pop-Location
    }
  }
  "apk" {
    Push-Location $App
    try {
      flutter clean
      flutter pub get
      flutter build apk --release
    } finally {
      Pop-Location
    }
  }
}
