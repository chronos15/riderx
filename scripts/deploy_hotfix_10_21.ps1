param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Run-Step([string]$Title, [scriptblock]$Action) {
  Write-Host "`n==> $Title" -ForegroundColor Cyan
  & $Action
  if ($LASTEXITCODE -ne 0) {
    throw "$Title falhou com código $LASTEXITCODE."
  }
}

Write-Host "Rider X - Hotfix 10.21 | Stripe Connect Brasil" -ForegroundColor Green

Run-Step "Vinculando o Supabase" {
  npx supabase link --project-ref $ProjectRef
}

Run-Step "Publicando stripe_connect 10.21" {
  npx supabase functions deploy stripe_connect --project-ref $ProjectRef
}

Write-Host "`nHotfix 10.21 publicado. Não é necessário db push nem recompilar os apps." -ForegroundColor Green
