param(
  [ValidateSet('validate', 'db-push')]
  [string]$Action = 'validate'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host 'Rider X 10.41 - Security Hardening compatível' -ForegroundColor Cyan

$Python = Get-Command python -ErrorAction SilentlyContinue
if (-not $Python) {
  throw 'Python não encontrado. Instale o Python 3 ou execute o verificador em outro ambiente.'
}

& $Python.Source .\scripts\verify_hotfix_10_41_security.py --release
if ($LASTEXITCODE -ne 0) {
  throw 'A validação do Hotfix 10.41 falhou. O banco não será alterado.'
}

if ($Action -eq 'validate') {
  Write-Host 'Validação concluída. Nenhuma alteração foi enviada ao Supabase.' -ForegroundColor Green
  exit 0
}

$Supabase = Get-Command supabase -ErrorAction SilentlyContinue
if (-not $Supabase) {
  throw 'Supabase CLI não encontrado. Instale a CLI e vincule o projeto antes do db push.'
}

Write-Host 'Publicando migrations no projeto Supabase já vinculado...' -ForegroundColor Yellow
& $Supabase.Source db push
if ($LASTEXITCODE -ne 0) {
  throw 'supabase db push falhou. Não publique os apps até corrigir o banco.'
}

Write-Host 'Migration publicada. Execute os checks de supabase/snippets/039_security_hardening_post_deploy_checks.sql.' -ForegroundColor Green
