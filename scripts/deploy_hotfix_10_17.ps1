param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh",
  [ValidateSet("run", "apk", "none")]
  [string]$FlutterAction = "run"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Assert-LastExitCode {
  param([string]$Message)
  if ($LASTEXITCODE -ne 0) { throw $Message }
}

function Invoke-Flutter {
  param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

  if (Get-Command fvm -ErrorAction SilentlyContinue) {
    & fvm flutter @Arguments
  }
  elseif (Get-Command flutter -ErrorAction SilentlyContinue) {
    & flutter @Arguments
  }
  else {
    throw "Flutter/FVM não encontrado no PATH."
  }

  Assert-LastExitCode "Falha ao executar Flutter: $($Arguments -join ' ')"
}

Set-Location $Root

Write-Host "[1/8] Vinculando Supabase..." -ForegroundColor Cyan
& npx supabase link --project-ref $ProjectRef
Assert-LastExitCode "Falha no supabase link."

Write-Host "[2/8] Conferindo configuração Stripe nativa..." -ForegroundColor Cyan
$Secrets = (& npx supabase secrets list --project-ref $ProjectRef 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) {
  Write-Warning "Não foi possível consultar os secrets. Confira manualmente as chaves Stripe."
}
else {
  $RequiredStripeSecrets = @(
    "STRIPE_SECRET_KEY",
    "STRIPE_PUBLISHABLE_KEY",
    "STRIPE_WEBHOOK_SECRET"
  )
  $MissingStripeSecrets = @()
  foreach ($Secret in $RequiredStripeSecrets) {
    if ($Secrets -notmatch $Secret) { $MissingStripeSecrets += $Secret }
  }
  if ($MissingStripeSecrets.Count -gt 0) {
    Write-Warning "Stripe ficará oculta no app até configurar: $($MissingStripeSecrets -join ', ')."
  }
  else {
    Write-Host "Secrets Stripe obrigatórios encontrados." -ForegroundColor Green
  }
}

Write-Host "[3/8] Publicando pagamentos 10.17..." -ForegroundColor Cyan
& npx supabase functions deploy create_payment_checkout --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de create_payment_checkout."

Write-Host "[4/8] Publicando webhook Stripe PaymentIntent..." -ForegroundColor Cyan
& npx supabase functions deploy stripe_payment_webhook --no-verify-jwt --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de stripe_payment_webhook."

Write-Host "[5/8] Publicando compatibilidade de retorno Stripe 10.16..." -ForegroundColor Cyan
& npx supabase functions deploy stripe_payment_return --no-verify-jwt --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de stripe_payment_return."

Write-Host "[6/8] Publicando estorno, cancelamento e expiração..." -ForegroundColor Cyan
& npx supabase functions deploy refund_payment --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de refund_payment."
& npx supabase functions deploy cancel_ride --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de cancel_ride."
& npx supabase functions deploy expire_ride --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de expire_ride."

if ($FlutterAction -eq "none") {
  Write-Host "[7/8] Flutter ignorado por -FlutterAction none." -ForegroundColor DarkGray
  Write-Host "[8/8] Publicação concluída. Recompile e reinstale o app Cliente." -ForegroundColor Green
  exit 0
}

Write-Host "[7/8] Atualizando o app Cliente..." -ForegroundColor Cyan
Set-Location (Join-Path $Root "apps\client_app")
Invoke-Flutter clean
Invoke-Flutter pub get

Write-Host "[8/8] Executando ação Flutter: $FlutterAction" -ForegroundColor Cyan
if ($FlutterAction -eq "apk") {
  Invoke-Flutter build apk --release
  Write-Host "APK gerado em apps\client_app\build\app\outputs\flutter-apk\app-release.apk" -ForegroundColor Green
}
else {
  Invoke-Flutter run
}
