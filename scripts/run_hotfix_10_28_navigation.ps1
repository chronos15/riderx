param(
  [ValidateSet("run", "analyze", "apk")]
  [string]$Action = "run"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$DriverApp = Join-Path $Root "apps\driver_app"

if (-not (Test-Path $DriverApp)) {
  throw "App motorista não encontrado em: ${DriverApp}"
}

Push-Location $DriverApp
try {
  flutter pub get

  switch ($Action) {
    "analyze" { flutter analyze }
    "apk"     { flutter build apk --release }
    default   { flutter run }
  }

  if ($LASTEXITCODE -ne 0) {
    throw "Flutter retornou código de erro ${LASTEXITCODE}."
  }
}
finally {
  Pop-Location
}
