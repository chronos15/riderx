param(
  [string]$ProjectRef = ""
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  $refFile = Join-Path $root "supabase\.temp\project-ref"
  if (Test-Path $refFile) {
    $ProjectRef = (Get-Content $refFile -Raw).Trim()
  }
}

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  throw "ProjectRef não encontrado. Informe: -ProjectRef SEU_PROJECT_REF"
}

Write-Host "Publicando Rider X Payments backend 10.9 no projeto $ProjectRef..." -ForegroundColor Cyan

npx supabase link --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao vincular o projeto Supabase." }

npx supabase functions deploy create_payment_checkout --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao publicar create_payment_checkout." }

Write-Host "" 
Write-Host "Hotfix 10.9 publicado." -ForegroundColor Green
Write-Host "Não execute db push e não gere novo APK." -ForegroundColor Yellow
Write-Host "Feche e abra o app, depois teste Carteira, cartão novo, cartão salvo e PIX."
Write-Host "Em caso de erro, confirme que a mensagem termina com [backend 10.9]."
