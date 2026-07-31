param(
  [switch]$RunFlutter
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot

Write-Host 'Validando RiderX Hotfix 10.40.3...' -ForegroundColor Cyan
python (Join-Path $PSScriptRoot 'validate_hotfix_10_40_3.py')
if ($LASTEXITCODE -ne 0) { throw 'Validacao estrutural falhou.' }

if ($RunFlutter) {
  Push-Location (Join-Path $Root 'apps\driver_app')
  try {
    & fvm flutter analyze
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze falhou.' }
    & fvm flutter test
    if ($LASTEXITCODE -ne 0) { throw 'flutter test falhou.' }
  }
  finally {
    Pop-Location
  }
}

Write-Host 'Hotfix 10.40.3 validado.' -ForegroundColor Green
