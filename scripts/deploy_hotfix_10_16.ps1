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

Write-Host "[1/9] Vinculando Supabase..." -ForegroundColor Cyan
& npx supabase link --project-ref $ProjectRef
Assert-LastExitCode "Falha no supabase link."

Write-Host "[2/9] Aplicando migration 028 (CPF/CNPJ do perfil)..." -ForegroundColor Cyan
& npx supabase db push
Assert-LastExitCode "Falha no supabase db push."

Write-Host "[3/9] Publicando create_payment_checkout 10.16..." -ForegroundColor Cyan
& npx supabase functions deploy create_payment_checkout --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de create_payment_checkout."

Write-Host "[4/9] Publicando webhook Stripe/Google Pay..." -ForegroundColor Cyan
& npx supabase functions deploy stripe_payment_webhook --no-verify-jwt --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de stripe_payment_webhook."

Write-Host "[5/9] Publicando retorno do Google Pay..." -ForegroundColor Cyan
& npx supabase functions deploy stripe_payment_return --no-verify-jwt --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de stripe_payment_return."

Write-Host "[6/9] Publicando estornos e cancelamentos..." -ForegroundColor Cyan
& npx supabase functions deploy refund_payment --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de refund_payment."
& npx supabase functions deploy cancel_ride --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de cancel_ride."
& npx supabase functions deploy expire_ride --project-ref $ProjectRef
Assert-LastExitCode "Falha no deploy de expire_ride."

Write-Host "[7/9] Conferindo secrets do Google Pay..." -ForegroundColor Cyan
$Secrets = (& npx supabase secrets list --project-ref $ProjectRef 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) {
  Write-Warning "Não foi possível consultar os secrets. Confira manualmente STRIPE_SECRET_KEY e STRIPE_WEBHOOK_SECRET."
}
elseif ($Secrets -notmatch "STRIPE_SECRET_KEY" -or $Secrets -notmatch "STRIPE_WEBHOOK_SECRET") {
  Write-Warning "Google Pay ficará oculto até configurar STRIPE_SECRET_KEY e STRIPE_WEBHOOK_SECRET. Consulte o README do Hotfix 10.16."
}
else {
  Write-Host "Secrets Stripe encontrados." -ForegroundColor Green
}

if ($FlutterAction -eq "none") {
  Write-Host "[8/9] Flutter ignorado por -FlutterAction none." -ForegroundColor DarkGray
  Write-Host "[9/9] Publicação concluída. Recompile o app Cliente antes de testar." -ForegroundColor Green
  exit 0
}

Write-Host "[8/9] Atualizando dependências do app Cliente..." -ForegroundColor Cyan
Set-Location (Join-Path $Root "apps\client_app")
Invoke-Flutter clean
Invoke-Flutter pub get

Write-Host "[9/9] Executando ação Flutter: $FlutterAction" -ForegroundColor Cyan
if ($FlutterAction -eq "apk") {
  Invoke-Flutter build apk --release
  Write-Host "APK gerado em apps\client_app\build\app\outputs\flutter-apk\app-release.apk" -ForegroundColor Green
}
else {
  Invoke-Flutter run
}
