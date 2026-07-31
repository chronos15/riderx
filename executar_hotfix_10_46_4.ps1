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
  [switch]$SkipLink
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
Set-Location -LiteralPath $Root

function Resolve-NpxCommand {
  $command = Get-Command 'npx.cmd' -ErrorAction SilentlyContinue
  if ($null -eq $command) { $command = Get-Command 'npx' -ErrorAction SilentlyContinue }
  if ($null -eq $command) {
    throw 'npx não encontrado. Instale o Node.js e abra uma nova janela do PowerShell.'
  }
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
  if ($exitCode -ne 0) {
    throw "Falha em '$Description' (exit code $exitCode)."
  }
}

function Ensure-AsaasCredentials {
  if ([string]::IsNullOrWhiteSpace($script:AsaasApiKey)) {
    $script:AsaasApiKey = Read-Host 'ASAAS_API_KEY'
  }
  if ([string]::IsNullOrWhiteSpace($script:AsaasWebhookToken)) {
    $script:AsaasWebhookToken = Read-Host 'ASAAS_WEBHOOK_TOKEN'
  }
  $script:AsaasApiKey = $script:AsaasApiKey.Trim()
  $script:AsaasWebhookToken = $script:AsaasWebhookToken.Trim()
  if ($script:AsaasApiKey.Length -lt 20) {
    throw 'ASAAS_API_KEY inválida. Use a chave do mesmo ambiente informado no parâmetro AsaasEnvironment.'
  }
  if ($script:AsaasWebhookToken.Length -lt 16) {
    throw 'ASAAS_WEBHOOK_TOKEN inválido. Use exatamente o token configurado no webhook do Asaas.'
  }
}

function Test-AsaasConnection {
  Ensure-AsaasCredentials
  $baseUrl = if ($AsaasEnvironment -eq 'production') {
    'https://api.asaas.com/v3'
  } else {
    'https://api-sandbox.asaas.com/v3'
  }
  $headers = @{
    'accept' = 'application/json'
    'access_token' = $script:AsaasApiKey
    'User-Agent' = "RiderX/10.46.4 PowerShell ($AsaasEnvironment)"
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
    health = @{ source = 'executar_hotfix_10_46_4.ps1'; version = '10.46.4' }
  } | ConvertTo-Json -Depth 6 -Compress
  Write-Host '[RUN] Validar endpoint e token do webhook' -ForegroundColor Cyan
  $webhookResponse = Invoke-RestMethod -Method Post -Uri $webhookUrl -Headers $webhookHeaders -Body $body -TimeoutSec 30
  if ($webhookResponse.health -ne $true -or $webhookResponse.backend_version -ne '10.46.4') {
    throw "O webhook respondeu, mas não confirmou o backend 10.46.4. Resposta: $($webhookResponse | ConvertTo-Json -Depth 6 -Compress)"
  }
  Write-Host '[OK] Webhook Asaas respondeu HTTP 200 com token válido e backend 10.46.4.' -ForegroundColor Green
}

$requiredFiles = @(
  'supabase\config.toml',
  'supabase\migrations\041_stage10_46_asaas_pix_multigateway.sql',
  'supabase\migrations\042_hotfix_10_46_3_asaas_pix_webhook_reliability.sql',
  'supabase\migrations\043_hotfix_10_46_4_driver_tax_document_wallet.sql',
  'supabase\functions\pix_payment_gateway\index.ts',
  'supabase\functions\asaas_webhook\index.ts',
  'supabase\functions\asaas_gateway_admin\index.ts',
  'supabase\functions\driver_wallet\index.ts',
  'apps\driver_app\lib\views\home\driver_profile_edit_page.dart',
  'apps\driver_app\lib\services\driver_service.dart'
)
foreach ($relativePath in $requiredFiles) {
  if (-not (Test-Path -LiteralPath (Join-Path $Root $relativePath))) {
    throw "Arquivo obrigatório ausente: $relativePath"
  }
}

$script:AsaasApiKey = $AsaasApiKey
$script:AsaasWebhookToken = $AsaasWebhookToken
$script:NpxCommand = Resolve-NpxCommand

Invoke-SupabaseCli -Description 'Verificar Supabase CLI' -CommandArgs @(
  '--yes', 'supabase@latest', '--version'
)

if (-not $SkipLink -and $Action -ne 'verify') {
  Invoke-SupabaseCli -Description 'Vincular projeto Supabase' -CommandArgs @(
    '--yes', 'supabase@latest', 'link', '--project-ref', $ProjectRef
  )
}

if ($Action -in @('all','secrets')) {
  Ensure-AsaasCredentials
  $tempSecrets = Join-Path ([System.IO.Path]::GetTempPath()) ("riderx-asaas-{0}.env" -f [Guid]::NewGuid().ToString('N'))
  try {
    [System.IO.File]::WriteAllLines(
      $tempSecrets,
      @(
        "ASAAS_ENVIRONMENT=$AsaasEnvironment",
        "ASAAS_API_KEY=$($script:AsaasApiKey)",
        "ASAAS_WEBHOOK_TOKEN=$($script:AsaasWebhookToken)"
      ),
      [System.Text.UTF8Encoding]::new($false)
    )
    Invoke-SupabaseCli -Description 'Publicar Secrets do Asaas' -CommandArgs @(
      '--yes', 'supabase@latest', 'secrets', 'set',
      '--env-file', $tempSecrets,
      '--project-ref', $ProjectRef
    )
  }
  finally {
    if (Test-Path -LiteralPath $tempSecrets) {
      Remove-Item -LiteralPath $tempSecrets -Force -ErrorAction SilentlyContinue
    }
  }
}

if ($Action -in @('all','db-push')) {
  Invoke-SupabaseCli -Description 'Aplicar migrations 10.46, 10.46.3 e 10.46.4' -CommandArgs @(
    '--yes', 'supabase@latest', 'db', 'push', '--linked', '--include-all'
  )
}

if ($Action -in @('all','functions')) {
  $jwtFunctions = @(
    'pix_payment_gateway',
    'asaas_gateway_admin',
    'create_payment_checkout',
    'driver_wallet',
    'driver_payout',
    'finish_ride',
    'refund_payment'
  )
  foreach ($functionName in $jwtFunctions) {
    $functionPath = Join-Path $Root "supabase\functions\$functionName\index.ts"
    if (-not (Test-Path -LiteralPath $functionPath)) {
      throw "Função obrigatória ausente: $functionName"
    }
    Invoke-SupabaseCli -Description "Publicar função $functionName" -CommandArgs @(
      '--yes', 'supabase@latest', 'functions', 'deploy', $functionName,
      '--project-ref', $ProjectRef
    )
  }

  Invoke-SupabaseCli -Description 'Publicar asaas_webhook sem JWT' -CommandArgs @(
    '--yes', 'supabase@latest', 'functions', 'deploy', 'asaas_webhook',
    '--project-ref', $ProjectRef, '--no-verify-jwt'
  )
}

if ($Action -in @('all','verify')) {
  Test-AsaasConnection
}

Write-Host ''
Write-Host '[OK] Rider X Hotfix 10.46.4 aplicado.' -ForegroundColor Green
Write-Host "Webhook: https://$ProjectRef.supabase.co/functions/v1/asaas_webhook" -ForegroundColor White
Write-Host 'IMPORTANTE: no Asaas, abra Integrações > Webhooks e reative/remova a penalização da fila que aparece como Interrompida.' -ForegroundColor Yellow
Write-Host 'Depois, no Admin Rider X, abra Pagamentos e Asaas e clique em Validar conexão.' -ForegroundColor Yellow
Write-Host 'Gere uma nova build do app Motorista para aplicar a máscara e a sincronização segura do CPF/CNPJ.' -ForegroundColor Yellow
