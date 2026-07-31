param(
  [ValidateSet('validate', 'db-push', 'functions', 'all')]
  [string]$Action = 'validate',
  [string]$ProjectRef = 'cfrhwerykoipspvuxsvh',
  [switch]$SkipLink
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Invoke-Step([string]$Title, [scriptblock]$ActionBlock) {
  Write-Host "`n==> $Title" -ForegroundColor Cyan
  & $ActionBlock
  if ($LASTEXITCODE -ne 0) {
    throw "$Title falhou com codigo $LASTEXITCODE. Nenhuma etapa posterior sera executada."
  }
}

function Resolve-Python {
  foreach ($name in @('python', 'py')) {
    $command = Get-Command $name -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
  }
  throw 'Python 3 nao encontrado. Execute a validacao em um ambiente com Python antes do deploy.'
}

function Invoke-Supabase([string[]]$Arguments) {
  $cli = Get-Command supabase -ErrorAction SilentlyContinue
  if ($cli) {
    & $cli.Source @Arguments
    return
  }
  $npx = Get-Command npx -ErrorAction SilentlyContinue
  if ($npx) {
    & $npx.Source --yes supabase @Arguments
    return
  }
  throw 'Supabase CLI nao encontrado. Instale a CLI ou disponibilize npx no PATH.'
}

Write-Host 'Rider X - Etapa 10.45 | Carteira e conciliacao financeira' -ForegroundColor Green
$Python = Resolve-Python
Invoke-Step 'Validando a Etapa 10.45 e a preservacao funcional' {
  & $Python .\scripts\verify_stage_10_45.py --enforce-preserved
}

if ($Action -eq 'validate') {
  Write-Host "`nValidacao concluida. Nenhuma alteracao foi enviada ao Supabase." -ForegroundColor Green
  exit 0
}

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  throw 'Informe -ProjectRef para qualquer publicacao remota.'
}

if (($Action -eq 'db-push' -or $Action -eq 'all') -and -not $SkipLink) {
  Invoke-Step "Vinculando projeto Supabase $ProjectRef" {
    Invoke-Supabase @('link', '--project-ref', $ProjectRef)
  }
}

if ($Action -eq 'db-push' -or $Action -eq 'all') {
  Invoke-Step 'Aplicando migrations pendentes, incluindo a 040' {
    Invoke-Supabase @('db', 'push')
  }
}

if ($Action -eq 'functions' -or $Action -eq 'all') {
  Invoke-Step 'Publicando driver_wallet com JWT obrigatorio' {
    Invoke-Supabase @('functions', 'deploy', 'driver_wallet', '--project-ref', $ProjectRef)
  }
  Invoke-Step 'Publicando driver_wallet_return como retorno publico' {
    Invoke-Supabase @('functions', 'deploy', 'driver_wallet_return', '--no-verify-jwt', '--project-ref', $ProjectRef)
  }
  Invoke-Step 'Publicando stripe_payment_webhook como webhook publico validado pela assinatura Stripe' {
    Invoke-Supabase @('functions', 'deploy', 'stripe_payment_webhook', '--no-verify-jwt', '--project-ref', $ProjectRef)
  }
}

Write-Host "`nPublicacao concluida para a acao '$Action'." -ForegroundColor Green
Write-Host 'Execute agora supabase/snippets/040_stage10_45_post_deploy_checks.sql no SQL Editor.' -ForegroundColor Yellow
Write-Host 'Mantenha driver_wallet_enabled=false ate concluir os testes controlados.' -ForegroundColor Yellow
