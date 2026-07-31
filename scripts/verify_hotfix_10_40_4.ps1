param([switch]$RunFlutter)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
python (Join-Path $PSScriptRoot 'validate_hotfix_10_40_4.py')
if ($LASTEXITCODE -ne 0) { throw 'Validacao estatica falhou.' }
if ($RunFlutter) {
  & (Join-Path $PSScriptRoot 'run_hotfix_10_40_4_firebase_messaging.ps1') -Action validate
}
Write-Host 'Hotfix 10.40.4 validado.' -ForegroundColor Green
