param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh",
  [ValidateSet("run", "apk", "none")]
  [string]$FlutterAction = "run"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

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

  if ($LASTEXITCODE -ne 0) {
    throw "Falha ao executar Flutter: $($Arguments -join ' ')"
  }
}

Set-Location $Root

Write-Host "[1/3] Vinculando Supabase..." -ForegroundColor Cyan
& npx supabase link --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha no supabase link." }

Write-Host "[2/3] Publicando create_payment_checkout 10.15..." -ForegroundColor Cyan
& npx supabase functions deploy create_payment_checkout --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha no deploy da Edge Function." }

if ($FlutterAction -eq "none") {
  Write-Host "Backend publicado. Recompile o app Cliente antes de testar." -ForegroundColor Green
  exit 0
}

Write-Host "[3/3] Atualizando app Cliente..." -ForegroundColor Cyan
Set-Location (Join-Path $Root "apps\client_app")
Invoke-Flutter clean
Invoke-Flutter pub get

if ($FlutterAction -eq "apk") {
  Invoke-Flutter build apk --release
  Write-Host "APK gerado em apps\client_app\build\app\outputs\flutter-apk\app-release.apk" -ForegroundColor Green
}
else {
  Invoke-Flutter run
}
