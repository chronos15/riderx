param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh",
  [string]$WalletAccessToken = "",
  [string]$WalletPublicKey = "",
  [string]$WalletWebhookSecret = ""
)

$ErrorActionPreference = "Stop"

function Read-SecretText([string]$Prompt) {
  $secure = Read-Host $Prompt -AsSecureString
  $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {
    return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
  }
  finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
  }
}

if ([string]::IsNullOrWhiteSpace($WalletAccessToken)) {
  $WalletAccessToken = Read-SecretText "Access Token de PRODUCAO da carteira (APP_USR-...)"
}
if ([string]::IsNullOrWhiteSpace($WalletPublicKey)) {
  $WalletPublicKey = Read-SecretText "Public Key de PRODUCAO da carteira (APP_USR-...)"
}

if (-not $WalletAccessToken.StartsWith("APP_USR-")) {
  throw "MERCADO_PAGO_WALLET_ACCESS_TOKEN deve ser a credencial de producao APP_USR-."
}
if (-not $WalletPublicKey.StartsWith("APP_USR-")) {
  throw "MERCADO_PAGO_WALLET_PUBLIC_KEY deve ser a credencial de producao APP_USR-."
}

Write-Host "Vinculando o projeto Supabase $ProjectRef..." -ForegroundColor Cyan
npx supabase link --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao vincular o projeto Supabase." }

Write-Host "Configurando credenciais isoladas da carteira..." -ForegroundColor Cyan
npx supabase secrets set `
  "MERCADO_PAGO_WALLET_ACCESS_TOKEN=$WalletAccessToken" `
  "MERCADO_PAGO_WALLET_PUBLIC_KEY=$WalletPublicKey" `
  --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao configurar os secrets da carteira." }

if (-not [string]::IsNullOrWhiteSpace($WalletWebhookSecret)) {
  npx supabase secrets set `
    "MERCADO_PAGO_WALLET_WEBHOOK_SECRET=$WalletWebhookSecret" `
    --project-ref $ProjectRef
  if ($LASTEXITCODE -ne 0) { throw "Falha ao configurar a assinatura produtiva do webhook." }
}

$functions = @(
  "create_payment_checkout",
  "refund_payment",
  "cancel_ride",
  "expire_ride"
)

foreach ($functionName in $functions) {
  Write-Host "Publicando $functionName..." -ForegroundColor Cyan
  npx supabase functions deploy $functionName --project-ref $ProjectRef
  if ($LASTEXITCODE -ne 0) { throw "Falha ao publicar $functionName." }
}

Write-Host "Publicando payment_webhook..." -ForegroundColor Cyan
npx supabase functions deploy payment_webhook --no-verify-jwt --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao publicar payment_webhook." }

Write-Host "Hotfix 10.10 publicado. Agora recompile o app Cliente (1.0.7+22)." -ForegroundColor Green
