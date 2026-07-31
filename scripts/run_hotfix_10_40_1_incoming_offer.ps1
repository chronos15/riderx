param(
  [ValidateSet('verify', 'analyze', 'test', 'run', 'apk-debug', 'apk-release')]
  [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$DriverApp = Join-Path $Root 'apps\driver_app'
$Verifier = Join-Path $PSScriptRoot 'verify_hotfix_10_40_1.ps1'

if (-not (Test-Path -LiteralPath $DriverApp -PathType Container)) {
  throw "App motorista não encontrado em: ${DriverApp}"
}

& $Verifier -Root $Root
if ($LASTEXITCODE -ne 0) {
  throw "A validação estrutural falhou com código ${LASTEXITCODE}."
}

if ($Action -eq 'verify') { exit 0 }

function Invoke-Flutter([string[]]$Arguments) {
  if (Get-Command fvm -ErrorAction SilentlyContinue) {
    & fvm flutter @Arguments
  } else {
    & flutter @Arguments
  }
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

Push-Location $DriverApp
try {
  Invoke-Flutter @('clean')
  Invoke-Flutter @('pub', 'get')

  switch ($Action) {
    'analyze'     { Invoke-Flutter @('analyze') }
    'test'        { Invoke-Flutter @('test') }
    'apk-debug'   { Invoke-Flutter @('build', 'apk', '--debug') }
    'apk-release' { Invoke-Flutter @('build', 'apk', '--release') }
    default       { Invoke-Flutter @('run') }
  }
}
finally {
  Pop-Location
}
