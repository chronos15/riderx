$ErrorActionPreference = "Stop"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ClientPath = Join-Path $ProjectRoot "apps\client_app"

if (-not (Test-Path $ClientPath)) {
  throw "App Cliente não encontrado em $ClientPath"
}

Set-Location $ClientPath

if (Get-Command fvm -ErrorAction SilentlyContinue) {
  fvm flutter clean
  fvm flutter pub get
  fvm flutter run
} elseif (Get-Command flutter -ErrorAction SilentlyContinue) {
  flutter clean
  flutter pub get
  flutter run
} else {
  throw "Flutter/FVM não encontrado no PATH. Instale o Flutter ou execute pelo terminal configurado do projeto."
}
