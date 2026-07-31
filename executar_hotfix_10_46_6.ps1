param(
  [ValidateSet('all','secrets','db-push','functions','verify','reconcile')]
  [string]$Action = 'all',

  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[a-z0-9]{20}$')]
  [string]$ProjectRef,

  [ValidateSet('sandbox','production')]
  [string]$AsaasEnvironment = 'sandbox',

  [string]$AsaasApiKey = '',
  [string]$AsaasWebhookToken = '',
  [string]$AdminJwt = '',
  [string]$SupabaseAnonKey = '',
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
  param(
    [Parameter(Mandatory = $true)][string[]]$CommandArgs,
    [Parameter(Mandatory = $true)][string]$Description
  )
  Write-Host "[RUN] $Description" -ForegroundColor Cyan
  & $script:NpxCommand @CommandArgs
  $exitCode = $LASTEXITCODE
  if ($null -eq $exitCode) { $exitCode = 0 }
  if ($exitCode -ne 0) { throw "Falha em '$Description' (exit code $exitCode)." }
}

function Ensure-AsaasCredentials {
  if ([string]::IsNullOrWhiteSpace($script:AsaasApiKey)) { $script:AsaasApiKey = Read-Host 'ASAAS_API_KEY' }
  if ([string]::IsNullOrWhiteSpace($script:AsaasWebhookToken)) { $script:AsaasWebhookToken = Read-Host 'ASAAS_WEBHOOK_TOKEN' }
  $script:AsaasApiKey = $script:AsaasApiKey.Trim()
  $script:AsaasWebhookToken = $script:AsaasWebhookToken.Trim()
  if ($script:AsaasApiKey.Length -lt 20) { throw 'ASAAS_API_KEY inválida para o ambiente informado.' }
  if ($script:AsaasWebhookToken.Length -lt 16) { throw 'ASAAS_WEBHOOK_TOKEN inválido.' }
}

function Invoke-AdminFunction {
  param([string]$FunctionName, [hashtable]$Body)
  if ([string]::IsNullOrWhiteSpace($AdminJwt) -or [string]::IsNullOrWhiteSpace($SupabaseAnonKey)) {
    throw 'Informe -AdminJwt e -SupabaseAnonKey para executar a conciliação administrativa.'
  }
  $headers = @{
    'content-type' = 'application/json'
    'authorization' = "Bearer $($AdminJwt.Trim())"
    'apikey' = $SupabaseAnonKey.Trim()
  }
  return Invoke-RestMethod -Method Post `
    -Uri "https://$ProjectRef.supabase.co/functions/v1/$FunctionName" `
    -Headers $headers -Body ($Body | ConvertTo-Json -Depth 12 -Compress) -TimeoutSec 120
}

function Test-AsaasConnection {
  Ensure-AsaasCredentials
  $baseUrl = if ($AsaasEnvironment -eq 'production') { 'https://api.asaas.com/v3' } else { 'https://api-sandbox.asaas.com/v3' }
  $headers = @{
    'accept' = 'application/json'
    'access_token' = $script:AsaasApiKey
    'User-Agent' = "RiderX/10.46.6 PowerShell ($AsaasEnvironment)"
  }
  Write-Host '[RUN] Validar credencial na API do Asaas' -ForegroundColor Cyan
  $null = Invoke-RestMethod -Method Get -Uri "$baseUrl/customers?limit=1&offset=0" -Headers $headers -TimeoutSec 30
  Write-Host '[OK] ASAAS_API_KEY aceita pelo Asaas.' -ForegroundColor Green

  $webhookUrl = "https://$ProjectRef.supabase.co/functions/v1/asaas_webhook"
  $webhookHeaders = @{
    'content-type' = 'application/json'
    'asaas-access-token' = $script:AsaasWebhookToken
  }
  $body = @{
    id = "riderx-powershell-$([Guid]::NewGuid().ToString('N'))"
    event = 'RIDERX_HEALTH_CHECK'
    health = @{ source = 'executar_hotfix_10_46_6.ps1'; version = '10.46.6' }
  } | ConvertTo-Json -Depth 6 -Compress
  Write-Host '[RUN] Validar endpoint e token do webhook' -ForegroundColor Cyan
  $webhookResponse = Invoke-RestMethod -Method Post -Uri $webhookUrl -Headers $webhookHeaders -Body $body -TimeoutSec 30
  if ($webhookResponse.health -ne $true -or $webhookResponse.backend_version -ne '10.46.6') {
    throw "O webhook não confirmou o backend 10.46.6. Resposta: $($webhookResponse | ConvertTo-Json -Depth 6 -Compress)"
  }
  Write-Host '[OK] Webhook respondeu HTTP 200 com backend 10.46.6.' -ForegroundColor Green

  if (-not [string]::IsNullOrWhiteSpace($AdminJwt) -and -not [string]::IsNullOrWhiteSpace($SupabaseAnonKey)) {
    Write-Host '[RUN] Validar serviço de conciliação com sessão administrativa' -ForegroundColor Cyan
    $reconciliationHealth = Invoke-AdminFunction -FunctionName 'financial_reconciliation' -Body @{ action = 'preview'; limit = 1 }
    if ($reconciliationHealth.data.backend_version -ne '10.46.6') {
      throw "financial_reconciliation não confirmou a versão 10.46.6."
    }
    Write-Host '[OK] Serviço de conciliação financeira online.' -ForegroundColor Green
  } else {
    Write-Host '[INFO] Validação administrativa da conciliação ignorada. Use -AdminJwt e -SupabaseAnonKey para executá-la.' -ForegroundColor Yellow
  }
}

function Invoke-RemoteReconciliation {
  $preview = Invoke-AdminFunction -FunctionName 'financial_reconciliation' -Body @{ action = 'preview'; limit = 100 }
  if ($preview.data.backend_version -ne '10.46.6') { throw 'Diagnóstico remoto está em versão diferente da 10.46.6.' }
  Write-Host '[OK] Diagnóstico financeiro administrativo disponível.' -ForegroundColor Green

  $run = Invoke-AdminFunction -FunctionName 'financial_reconciliation' -Body @{ action = 'run'; limit = 100 }
  Write-Host ("[OK] Conciliação: processados={0}, sucesso={1}, falhas={2}" -f `
    $run.data.summary.processed, $run.data.summary.succeeded, $run.data.summary.failed) -ForegroundColor Green

  $summary = $run.data.after.summary
  $topupRefundMismatch = if ($null -eq $summary.topup_refund_without_ledger) { 0 } else { $summary.topup_refund_without_ledger }
  $critical = [int]$summary.webhook_dead_letter + [int]$summary.approved_not_reflected + `
    [int]$summary.topup_paid_without_ledger + [int]$topupRefundMismatch
  if ($critical -gt 0) {
    Write-Host "[ATENÇÃO] Permaneceram $critical divergência(s) crítica(s). Consulte Financeiro no Admin." -ForegroundColor Yellow
  } else {
    Write-Host '[OK] Nenhuma divergência crítica detectada após a conciliação.' -ForegroundColor Green
  }
}

$requiredFiles = @(
  'supabase\config.toml',
  'supabase\migrations\041_stage10_46_asaas_pix_multigateway.sql',
  'supabase\migrations\042_hotfix_10_46_3_asaas_pix_webhook_reliability.sql',
  'supabase\migrations\043_hotfix_10_46_4_driver_tax_document_wallet.sql',
  'supabase\migrations\044_hotfix_10_46_5_payment_reference_tax_document_scope.sql',
  'supabase\migrations\045_hotfix_10_46_6_financial_stabilization.sql',
  'supabase\functions\_shared\asaas.ts',
  'supabase\functions\_shared\asaas_reconciliation.ts',
  'supabase\functions\_shared\asaas_webhook_queue.ts',
  'supabase\functions\_shared\driver_payout_refund.ts',
  'supabase\functions\pix_payment_gateway\index.ts',
  'supabase\functions\asaas_webhook\index.ts',
  'supabase\functions\asaas_gateway_admin\index.ts',
  'supabase\functions\financial_reconciliation\index.ts',
  'supabase\functions\driver_wallet\index.ts',
  'apps\admin_panel\src\views\finance\FinancePage.tsx'
)
foreach ($relativePath in $requiredFiles) {
  if (-not (Test-Path -LiteralPath (Join-Path $Root $relativePath))) { throw "Arquivo obrigatório ausente: $relativePath" }
}

$verifyScript = Join-Path $Root 'scripts\verify_hotfix_10_46_6.py'
$python = Get-Command 'python.exe' -ErrorAction SilentlyContinue
if ($null -eq $python) { $python = Get-Command 'python' -ErrorAction SilentlyContinue }
if ($null -ne $python -and (Test-Path -LiteralPath $verifyScript)) {
  Write-Host '[RUN] Validação estrutural e de cenários locais' -ForegroundColor Cyan
  & $python.Source $verifyScript
  if ($LASTEXITCODE -ne 0) { throw 'Validação local do Hotfix 10.46.6 falhou.' }
}

$script:AsaasApiKey = $AsaasApiKey
$script:AsaasWebhookToken = $AsaasWebhookToken
$script:NpxCommand = Resolve-NpxCommand

Invoke-SupabaseCli -Description 'Verificar Supabase CLI' -CommandArgs @('--yes', 'supabase@latest', '--version')

if (-not $SkipLink -and $Action -notin @('verify','reconcile')) {
  Invoke-SupabaseCli -Description 'Vincular projeto Supabase' -CommandArgs @('--yes', 'supabase@latest', 'link', '--project-ref', $ProjectRef)
}

if ($Action -in @('all','secrets')) {
  Ensure-AsaasCredentials
  $tempSecrets = Join-Path ([System.IO.Path]::GetTempPath()) ("riderx-asaas-{0}.env" -f [Guid]::NewGuid().ToString('N'))
  try {
    [System.IO.File]::WriteAllLines($tempSecrets, @(
      "ASAAS_ENVIRONMENT=$AsaasEnvironment",
      "ASAAS_API_KEY=$($script:AsaasApiKey)",
      "ASAAS_WEBHOOK_TOKEN=$($script:AsaasWebhookToken)"
    ), [System.Text.UTF8Encoding]::new($false))
    Invoke-SupabaseCli -Description 'Publicar Secrets do Asaas' -CommandArgs @(
      '--yes', 'supabase@latest', 'secrets', 'set', '--env-file', $tempSecrets, '--project-ref', $ProjectRef
    )
  } finally {
    if (Test-Path -LiteralPath $tempSecrets) { Remove-Item -LiteralPath $tempSecrets -Force -ErrorAction SilentlyContinue }
  }
}

if ($Action -in @('all','db-push')) {
  Invoke-SupabaseCli -Description 'Aplicar migrations até o Hotfix 10.46.6' -CommandArgs @(
    '--yes', 'supabase@latest', 'db', 'push', '--linked', '--include-all'
  )
}

if ($Action -in @('all','functions')) {
  $jwtFunctions = @(
    'pix_payment_gateway',
    'asaas_gateway_admin',
    'financial_reconciliation',
    'create_payment_checkout',
    'driver_wallet',
    'driver_payout',
    'finish_ride',
    'refund_payment'
  )
  foreach ($functionName in $jwtFunctions) {
    $functionPath = Join-Path $Root "supabase\functions\$functionName\index.ts"
    if (-not (Test-Path -LiteralPath $functionPath)) { throw "Função obrigatória ausente: $functionName" }
    Invoke-SupabaseCli -Description "Publicar função $functionName" -CommandArgs @(
      '--yes', 'supabase@latest', 'functions', 'deploy', $functionName, '--project-ref', $ProjectRef
    )
  }
  Invoke-SupabaseCli -Description 'Publicar asaas_webhook sem JWT' -CommandArgs @(
    '--yes', 'supabase@latest', 'functions', 'deploy', 'asaas_webhook', '--project-ref', $ProjectRef, '--no-verify-jwt'
  )
}

if ($Action -in @('all','verify')) { Test-AsaasConnection }
if ($Action -eq 'reconcile' -or ($Action -eq 'all' -and -not [string]::IsNullOrWhiteSpace($AdminJwt))) {
  Invoke-RemoteReconciliation
}

Write-Host ''
Write-Host '[OK] Rider X Hotfix 10.46.6 aplicado.' -ForegroundColor Green
Write-Host "Webhook: https://$ProjectRef.supabase.co/functions/v1/asaas_webhook" -ForegroundColor White
Write-Host 'Admin: Financeiro → Integridade financeira → Reconciliar agora.' -ForegroundColor Yellow
Write-Host 'Para homologação completa com cobranças Sandbox, execute scripts\test_financial_flow_10_46_6.ps1.' -ForegroundColor Yellow
