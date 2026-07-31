param(
  [ValidateSet("run", "analyze", "apk")]
  [string]$Action = "run"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root "apps\driver_app"

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw "Flutter não foi encontrado no PATH. Configure o Flutter e abra um novo PowerShell."
}

Push-Location $App
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw "flutter pub get falhou." }

  switch ($Action) {
    "analyze" { flutter analyze }
    "apk" { flutter build apk --release }
    default { flutter run }
  }

  exit $LASTEXITCODE
}
finally {
  Pop-Location
}
