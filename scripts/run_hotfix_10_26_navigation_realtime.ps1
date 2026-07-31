param(
  [ValidateSet("run", "apk", "analyze")]
  [string]$Action = "run"
)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root "apps\driver_app"
Set-Location $App
& fvm flutter pub get
if ($LASTEXITCODE -ne 0) { throw "Falha no flutter pub get" }
if ($Action -eq "analyze") { & fvm flutter analyze; exit $LASTEXITCODE }
if ($Action -eq "apk") { & fvm flutter build apk --release; exit $LASTEXITCODE }
& fvm flutter run
