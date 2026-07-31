param(
  [ValidateSet('all','secrets','db-push','functions','verify')]
  [string]$Action = 'all',

  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[a-z0-9]{20}$')]
  [string]$ProjectRef,

  [ValidateSet('sandbox','production')]
  [string]$AsaasEnvironment = 'sandbox',

  [string]$AsaasApiKey = '',
  [string]$AsaasWebhookToken = '',
  [string]$StripeSecretKey = '',
  [string]$StripePublishableKey = '',
  [string]$StripeWebhookSecret = '',
  [string]$StripeConnectWebhookSecret = '',
  [switch]$SkipLink
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
Set-Location -LiteralPath $Root

function Resolve-NpxCommand {
  $command = Get-Command 'npx.cmd' -ErrorAction SilentlyContinue
  if ($null -eq $command) { $command = Get-Command 'npx' -ErrorAction SilentlyContinue }
  if ($null -eq $command) { throw 'npx não encontrado. Instale o Node.js e abra uma nova janela do PowerShell.' }
  return $command.Source
}

function Invoke-SupabaseCli {
  param([string[]]$CommandArgs, [string]$Description)
  Write-Host "[RUN] $Description" -ForegroundColor Cyan
  & $script:NpxCommand @CommandArgs
  if ($LASTEXITCODE -ne 0) { throw "Falha em '$Description' (exit code $LASTEXITCODE)." }
}

function Invoke-LocalValidation {
  $verifyScript = Join-Path $Root 'scripts\verify_hotfix_10_46_7.py'
  $python = Get-Command 'python.exe' -ErrorAction SilentlyContinue
  if ($null -eq $python) { $python = Get-Command 'python' -ErrorAction SilentlyContinue }
  if ($null -eq $python) {
    Write-Host '[INFO] Python não encontrado; validação estrutural automática ignorada.' -ForegroundColor Yellow
    return
  }
  & $python.Source $verifyScript
  if ($LASTEXITCODE -ne 0) { throw 'Validação local do Hotfix 10.46.7 falhou.' }
}

function Publish-ProvidedSecrets {
  $lines = New-Object System.Collections.Generic.List[string]
  if (-not [string]::IsNullOrWhiteSpace($AsaasApiKey)) {
    $lines.Add("ASAAS_ENVIRONMENT=$AsaasEnvironment")
    $lines.Add("ASAAS_API_KEY=$($AsaasApiKey.Trim())")
  }
  if (-not [string]::IsNullOrWhiteSpace($AsaasWebhookToken)) {
    $lines.Add("ASAAS_WEBHOOK_TOKEN=$($AsaasWebhookToken.Trim())")
  }
  if (-not [string]::IsNullOrWhiteSpace($StripeSecretKey)) {
    $lines.Add("STRIPE_SECRET_KEY=$($StripeSecretKey.Trim())")
  }
  if (-not [string]::IsNullOrWhiteSpace($StripePublishableKey)) {
    $lines.Add("STRIPE_PUBLISHABLE_KEY=$($StripePublishableKey.Trim())")
  }
  if (-not [string]::IsNullOrWhiteSpace($StripeWebhookSecret)) {
    $lines.Add("STRIPE_WEBHOOK_SECRET=$($StripeWebhookSecret.Trim())")
  }
  if (-not [string]::IsNullOrWhiteSpace($StripeConnectWebhookSecret)) {
    $lines.Add("STRIPE_CONNECT_WEBHOOK_SECRET=$($StripeConnectWebhookSecret.Trim())")
  }
  if ($lines.Count -eq 0) {
    Write-Host '[INFO] Nenhum Secret informado; os Secrets atuais do Supabase serão preservados.' -ForegroundColor Yellow
    return
  }
  $temp = Join-Path ([System.IO.Path]::GetTempPath()) ("riderx-10-46-7-{0}.env" -f [Guid]::NewGuid().ToString('N'))
  try {
    [System.IO.File]::WriteAllLines($temp, $lines, [System.Text.UTF8Encoding]::new($false))
    Invoke-SupabaseCli -Description 'Publicar Secrets informados' -CommandArgs @(
      '--yes','supabase@latest','secrets','set','--env-file',$temp,'--project-ref',$ProjectRef
    )
  } finally {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
  }
}

function Test-ProvidedGateways {
  if (-not [string]::IsNullOrWhiteSpace($AsaasApiKey)) {
    $baseUrl = if ($AsaasEnvironment -eq 'production') { 'https://api.asaas.com/v3' } else { 'https://api-sandbox.asaas.com/v3' }
    $headers = @{ accept='application/json'; access_token=$AsaasApiKey.Trim(); 'User-Agent'='RiderX/10.46.7' }
    $null = Invoke-RestMethod -Method Get -Uri "$baseUrl/customers?limit=1&offset=0" -Headers $headers -TimeoutSec 30
    Write-Host '[OK] Credencial Asaas aceita.' -ForegroundColor Green
  }
  if (-not [string]::IsNullOrWhiteSpace($AsaasWebhookToken)) {
    $headers = @{ 'content-type'='application/json'; 'asaas-access-token'=$AsaasWebhookToken.Trim() }
    $body = @{ id="riderx-10-46-7-$([Guid]::NewGuid().ToString('N'))"; event='RIDERX_HEALTH_CHECK'; health=@{ version='10.46.7' } } | ConvertTo-Json -Depth 5 -Compress
    $response = Invoke-RestMethod -Method Post -Uri "https://$ProjectRef.supabase.co/functions/v1/asaas_webhook" -Headers $headers -Body $body -TimeoutSec 30
    if ($response.backend_version -ne '10.46.7') { throw 'asaas_webhook ainda não está na versão 10.46.7.' }
    Write-Host '[OK] Webhook Asaas respondeu com backend 10.46.7.' -ForegroundColor Green
  }
  if (-not [string]::IsNullOrWhiteSpace($StripeSecretKey)) {
    $headers = @{ Authorization="Bearer $($StripeSecretKey.Trim())" }
    $null = Invoke-RestMethod -Method Get -Uri 'https://api.stripe.com/v1/account' -Headers $headers -TimeoutSec 30
    Write-Host '[OK] STRIPE_SECRET_KEY aceita pela Stripe.' -ForegroundColor Green
  }
}

$required = @(
  'supabase\migrations\046_hotfix_10_46_7_driver_wallet_card_stripe_balance.sql',
  'supabase\functions\pix_payment_gateway\index.ts',
  'supabase\functions\driver_wallet\index.ts',
  'supabase\functions\stripe_payment_webhook\index.ts',
  'apps\driver_app\lib\views\home\driver_wallet_page.dart',
  'apps\driver_app\lib\services\stripe_payment_service.dart',
  'apps\admin_panel\src\views\settings\OperationsSettings.tsx'
)
foreach ($relative in $required) {
  if (-not (Test-Path -LiteralPath (Join-Path $Root $relative))) { throw "Arquivo obrigatório ausente: $relative" }
}

Invoke-LocalValidation
$script:NpxCommand = Resolve-NpxCommand
Invoke-SupabaseCli -Description 'Verificar Supabase CLI' -CommandArgs @('--yes','supabase@latest','--version')

if (-not $SkipLink -and $Action -notin @('verify')) {
  Invoke-SupabaseCli -Description 'Vincular projeto Supabase' -CommandArgs @('--yes','supabase@latest','link','--project-ref',$ProjectRef)
}
if ($Action -in @('all','secrets')) { Publish-ProvidedSecrets }
if ($Action -in @('all','db-push')) {
  Invoke-SupabaseCli -Description 'Aplicar migrations até 10.46.7' -CommandArgs @('--yes','supabase@latest','db','push','--linked','--include-all')
}
if ($Action -in @('all','functions')) {
  $jwtFunctions = @(
    'pix_payment_gateway','driver_wallet','create_payment_checkout','asaas_gateway_admin',
    'financial_reconciliation','driver_payout','finish_ride','refund_payment'
  )
  foreach ($name in $jwtFunctions) {
    Invoke-SupabaseCli -Description "Publicar função $name" -CommandArgs @('--yes','supabase@latest','functions','deploy',$name,'--project-ref',$ProjectRef)
  }
  foreach ($name in @('asaas_webhook','stripe_payment_webhook')) {
    Invoke-SupabaseCli -Description "Publicar função $name sem JWT" -CommandArgs @('--yes','supabase@latest','functions','deploy',$name,'--project-ref',$ProjectRef,'--no-verify-jwt')
  }
}
if ($Action -in @('all','verify')) { Test-ProvidedGateways }

Write-Host ''
Write-Host '[OK] Rider X Hotfix 10.46.7 aplicado.' -ForegroundColor Green
Write-Host 'Cliente: o Pix Asaas não chama mais safeAsaasPayment sem import.' -ForegroundColor White
Write-Host 'Motorista: cartão Stripe e uso de saldo Stripe Connect disponíveis na carteira.' -ForegroundColor White
Write-Host 'Gere uma nova build do app Motorista por causa do flutter_stripe.' -ForegroundColor Yellow
