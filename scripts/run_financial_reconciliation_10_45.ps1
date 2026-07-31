param(
  [ValidateSet('contracts','quality','local')][string]$Mode = 'quality'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

python .\scripts\verify_stage_10_45.py --enforce-preserved
if ($LASTEXITCODE -ne 0) { throw 'Validação estrutural da Etapa 10.45 falhou.' }

node --test --test-reporter=spec .\tests\regression\contracts\*.test.mjs
if ($LASTEXITCODE -ne 0) { throw 'Contratos financeiros falharam.' }

if ($Mode -eq 'contracts') { exit 0 }

if (Get-Command flutter -ErrorAction SilentlyContinue) {
  Push-Location .\apps\driver_app
  try {
    flutter analyze
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze do Motorista falhou.' }
    flutter test
    if ($LASTEXITCODE -ne 0) { throw 'flutter test do Motorista falhou.' }
  } finally { Pop-Location }
} else {
  Write-Warning 'Flutter não encontrado; análise/testes do Motorista não executados.'
}

if (Get-Command npm -ErrorAction SilentlyContinue) {
  Push-Location .\apps\admin_panel
  try {
    if (Test-Path .\package-lock.json) { npm ci } else { npm install }
    if ($LASTEXITCODE -ne 0) { throw 'Instalação do Admin falhou.' }
    npm run typecheck
    if ($LASTEXITCODE -ne 0) { throw 'Typecheck do Admin falhou.' }
  } finally { Pop-Location }
}

if ($Mode -eq 'local') {
  if (-not (Get-Command supabase -ErrorAction SilentlyContinue)) { throw 'Supabase CLI não encontrado.' }
  if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker não encontrado.' }
  powershell -ExecutionPolicy Bypass -File .\scripts\run_regression_10_43.ps1 -Mode local
  if ($LASTEXITCODE -ne 0) { throw 'Regressão local anterior falhou.' }
}
