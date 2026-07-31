param(
  [switch]$RunClient,
  [switch]$BuildApk
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "RiderX Hotfix 10.40.36 - banco e Edge Function"
npx supabase db push
npx supabase functions deploy create_payment_checkout

Push-Location (Join-Path $Root "apps/client_app")
try {
  flutter clean
  flutter pub get
  flutter analyze
  if ($BuildApk) {
    flutter build apk --debug
  } elseif ($RunClient) {
    flutter run
  }
} finally {
  Pop-Location
}
