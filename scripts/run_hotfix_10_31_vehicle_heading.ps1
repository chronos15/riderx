param(
  [ValidateSet('run', 'analyze', 'apk')]
  [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$DriverApp = Join-Path $Root 'apps\driver_app'
Set-Location $DriverApp

flutter clean
flutter pub get

switch ($Action) {
  'analyze' { flutter analyze }
  'apk'     { flutter build apk --release }
  default   { flutter run }
}
