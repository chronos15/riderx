param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh",
  [ValidateSet("none", "client", "driver", "apk")]
  [string]$FlutterAction = "none"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Run-Step([string]$Title, [scriptblock]$Action) {
  Write-Host "`n==> $Title" -ForegroundColor Cyan
  & $Action
  if ($LASTEXITCODE -ne 0) { throw "$Title falhou com código $LASTEXITCODE." }
}

function Try-External([string]$Title, [scriptblock]$Action) {
  Write-Host "`n==> $Title" -ForegroundColor DarkCyan
  & $Action
  if ($LASTEXITCODE -ne 0) {
    Write-Warning "$Title não foi concluído. Continue apenas se o recurso já não existir."
  }
}

Write-Host "Rider X - Etapa 10.20 | Stripe + Stripe Connect" -ForegroundColor Green

# Um ZIP de patch não consegue apagar arquivos antigos. Esta limpeza garante que
# nenhum runtime Mercado Pago continue no projeto após a extração.
$obsoletePaths = @(
  "apps/client_app/lib/views/home/transparent_card_page.dart",
  "supabase/functions/_shared/mercado_pago.ts",
  "supabase/functions/payment_webhook",
  "supabase/functions/stripe_payment_return"
)
foreach ($relative in $obsoletePaths) {
  $path = Join-Path $Root $relative
  if (Test-Path $path) {
    Remove-Item $path -Recurse -Force
    Write-Host "Removido: $relative" -ForegroundColor DarkGray
  }
}

Run-Step "Vinculando o Supabase" { npx supabase link --project-ref $ProjectRef }
Run-Step "Aplicando migration 030" { npx supabase db push }

$functions = @(
  @{ Name = "request_ride"; Public = $false },
  @{ Name = "create_payment_checkout"; Public = $false },
  @{ Name = "stripe_payment_webhook"; Public = $true },
  @{ Name = "stripe_connect"; Public = $false },
  @{ Name = "stripe_connect_return"; Public = $true },
  @{ Name = "finish_ride"; Public = $false },
  @{ Name = "refund_payment"; Public = $false },
  @{ Name = "cancel_ride"; Public = $false },
  @{ Name = "expire_ride"; Public = $false }
)
foreach ($function in $functions) {
  $name = $function.Name
  if ($function.Public) {
    Run-Step "Publicando $name" { npx supabase functions deploy $name --no-verify-jwt --project-ref $ProjectRef }
  } else {
    Run-Step "Publicando $name" { npx supabase functions deploy $name --project-ref $ProjectRef }
  }
}

Try-External "Excluindo função legada payment_webhook" {
  npx supabase functions delete payment_webhook --project-ref $ProjectRef --yes
}
Try-External "Excluindo função legada stripe_payment_return" {
  npx supabase functions delete stripe_payment_return --project-ref $ProjectRef --yes
}

$mpSecrets = @(
  "MERCADO_PAGO_ACCESS_TOKEN",
  "MERCADO_PAGO_PUBLIC_KEY",
  "MERCADO_PAGO_WEBHOOK_SECRET",
  "MERCADO_PAGO_ENVIRONMENT",
  "MERCADO_PAGO_WALLET_ACCESS_TOKEN",
  "MERCADO_PAGO_WALLET_PUBLIC_KEY",
  "MERCADO_PAGO_WALLET_WEBHOOK_SECRET"
)
foreach ($secret in $mpSecrets) {
  Try-External "Removendo secret legado $secret" {
    npx supabase secrets unset $secret --project-ref $ProjectRef
  }
}

Run-Step "Flutter clean do Cliente" {
  Push-Location (Join-Path $Root "apps/client_app")
  try { fvm flutter clean } finally { Pop-Location }
}
Run-Step "Flutter pub get do Cliente" {
  Push-Location (Join-Path $Root "apps/client_app")
  try { fvm flutter pub get } finally { Pop-Location }
}
Run-Step "Flutter clean do Motorista" {
  Push-Location (Join-Path $Root "apps/driver_app")
  try { fvm flutter clean } finally { Pop-Location }
}
Run-Step "Flutter pub get do Motorista" {
  Push-Location (Join-Path $Root "apps/driver_app")
  try { fvm flutter pub get } finally { Pop-Location }
}

switch ($FlutterAction) {
  "client" {
    Push-Location (Join-Path $Root "apps/client_app")
    try { fvm flutter run } finally { Pop-Location }
  }
  "driver" {
    Push-Location (Join-Path $Root "apps/driver_app")
    try { fvm flutter run } finally { Pop-Location }
  }
  "apk" {
    Push-Location (Join-Path $Root "apps/client_app")
    try { fvm flutter build apk --release } finally { Pop-Location }
    Push-Location (Join-Path $Root "apps/driver_app")
    try { fvm flutter build apk --release } finally { Pop-Location }
  }
}

Write-Host "`nEtapa 10.20 publicada. Configure os dois webhooks Stripe antes dos testes." -ForegroundColor Green
