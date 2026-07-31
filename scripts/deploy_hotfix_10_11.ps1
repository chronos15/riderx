param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh"
)

$ErrorActionPreference = "Stop"

Write-Host "Vinculando o projeto Supabase $ProjectRef..." -ForegroundColor Cyan
npx supabase link --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao vincular o projeto Supabase." }

Write-Host "Aplicando a migration 027 da Carteira..." -ForegroundColor Cyan
npx supabase db push
if ($LASTEXITCODE -ne 0) { throw "Falha ao aplicar as migrations." }

Write-Host "Publicando create_payment_checkout 10.11..." -ForegroundColor Cyan
npx supabase functions deploy create_payment_checkout --project-ref $ProjectRef
if ($LASTEXITCODE -ne 0) { throw "Falha ao publicar create_payment_checkout." }

Write-Host "Hotfix 10.11 publicado no backend." -ForegroundColor Green
Write-Host "Recompile o app Cliente 1.0.8+23 para liberar exclusao e metodo padrao." -ForegroundColor Yellow
