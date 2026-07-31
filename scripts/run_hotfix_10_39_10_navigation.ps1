param(
  [ValidateSet('verify', 'analyze', 'run', 'apk')]
  [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$DriverApp = Join-Path $Root 'apps\driver_app'
$Verifier = Join-Path $PSScriptRoot 'verify_hotfix_10_39_10.ps1'

if (-not (Test-Path -LiteralPath $DriverApp -PathType Container)) {
  throw "App motorista não encontrado em: ${DriverApp}"
}

& $Verifier -Root $Root
if ($LASTEXITCODE -ne 0) {
  throw "A validação estrutural falhou com código ${LASTEXITCODE}."
}

if ($Action -eq 'verify') {
  exit 0
}

Push-Location $DriverApp
try {
  flutter clean
  if ($LASTEXITCODE -ne 0) {
    throw "flutter clean falhou em ${DriverApp}."
  }

  flutter pub get
  if ($LASTEXITCODE -ne 0) {
    throw "flutter pub get falhou em ${DriverApp}."
  }

  switch ($Action) {
    'analyze' { flutter analyze }
    'apk'     { flutter build apk --release }
    default   { flutter run }
  }

  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou em ${DriverApp} durante a ação '${Action}'."
  }
}
finally {
  Pop-Location
}
