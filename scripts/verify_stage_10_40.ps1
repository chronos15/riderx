param(
  [switch]$SkipFlutter,
  [switch]$SkipAdmin
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Invoke-Flutter([string]$AppPath, [string[]]$Arguments) {
  Push-Location (Join-Path $Root $AppPath)
  try {
    if (-not (Test-Path .env)) { Copy-Item .env.example .env }
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter @Arguments
    } else {
      & flutter @Arguments
    }
    if ($LASTEXITCODE -ne 0) { throw "Flutter falhou em ${AppPath}: $($Arguments -join ' ')" }
  } finally { Pop-Location }
}

python .\scripts\validate_stage_10_40.py
if ($LASTEXITCODE -ne 0) { throw "Validação estática falhou." }

if (-not $SkipFlutter) {
  foreach ($App in @("apps/client_app", "apps/driver_app")) {
    Invoke-Flutter $App @("pub", "get")
    Invoke-Flutter $App @("analyze")
    Invoke-Flutter $App @("test")
  }
}

if (-not $SkipAdmin) {
  Push-Location .\apps\admin_panel
  try {
    if (-not (Test-Path .env)) { Copy-Item .env.example .env }
    npm install --ignore-scripts --no-audit --no-fund
    if ($LASTEXITCODE -ne 0) { throw "npm install falhou." }
    npm run build
    if ($LASTEXITCODE -ne 0) { throw "Build do painel falhou." }
  } finally { Pop-Location }
}

Write-Host "RiderX Etapa 10.40 validada com sucesso." -ForegroundColor Green
