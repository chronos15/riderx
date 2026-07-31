$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$client = Join-Path $root "apps\client_app"

if (-not (Test-Path $client)) {
    throw "Pasta apps\client_app não encontrada. Execute o script dentro do projeto RiderX."
}

Set-Location $client

if (Get-Command fvm -ErrorAction SilentlyContinue) {
    fvm flutter clean
    fvm flutter pub get
    fvm flutter run
} elseif (Get-Command flutter -ErrorAction SilentlyContinue) {
    flutter clean
    flutter pub get
    flutter run
} else {
    throw "Flutter/FVM não encontrado no PATH."
}
