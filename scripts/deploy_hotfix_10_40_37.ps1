param(
  [Parameter(Mandatory = $true)]
  [string]$ScheduleCronSecret,
  [switch]$RunClient,
  [switch]$RunDriver,
  [switch]$BuildApks
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "RiderX Hotfix 10.40.37 - migration, agenda e passageiros"
npx supabase db push
npx supabase secrets set SCHEDULE_CRON_SECRET="$ScheduleCronSecret"
npx supabase functions deploy request_ride
npx supabase functions deploy respond_scheduled_ride
npx supabase functions deploy process_scheduled_rides --no-verify-jwt

Write-Host "Configure o cron de 1 minuto usando:"
Write-Host "supabase/snippets/038_schedule_processor_cron.sql.example"

if ($RunClient -or $BuildApks) {
  Push-Location (Join-Path $Root "apps/client_app")
  try {
    flutter clean
    flutter pub get
    flutter analyze
    if ($BuildApks) { flutter build apk --debug }
    elseif ($RunClient) { flutter run }
  } finally { Pop-Location }
}

if ($RunDriver -or $BuildApks) {
  Push-Location (Join-Path $Root "apps/driver_app")
  try {
    flutter clean
    flutter pub get
    flutter analyze
    if ($BuildApks) { flutter build apk --debug }
    elseif ($RunDriver) { flutter run }
  } finally { Pop-Location }
}
