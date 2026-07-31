param(
  [ValidateSet("validate", "db", "analyze", "run", "apk")]
  [string]$Action = "validate"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$DriverApp = Join-Path $Root "apps\driver_app"
$Migration = Join-Path $Root "supabase\migrations\031_stage10_35_offer_presentation_window.sql"

function Assert-Contains([string]$Path, [string]$Text) {
  if (-not (Test-Path $Path)) { throw "Arquivo não encontrado: $Path" }
  $Content = Get-Content $Path -Raw
  if (-not $Content.Contains($Text)) {
    throw "Validação falhou em ${Path}: não contém '$Text'."
  }
}

function Invoke-Flutter([string[]]$Arguments) {
  Push-Location $DriverApp
  try {
    & flutter @Arguments
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em ${DriverApp}: $($Arguments -join ' ')"
    }
  }
  finally {
    Pop-Location
  }
}

Assert-Contains $Migration "present_driver_offer_rpc"
Assert-Contains (Join-Path $DriverApp "lib\controllers\driver_controller.dart") "presentIncomingOffer"
Assert-Contains (Join-Path $DriverApp "lib\views\home\driver_operation_page.dart") "_OfferAcceptButton"
Assert-Contains (Join-Path $DriverApp "lib\services\ride_service.dart") "presentRideOffer"

switch ($Action) {
  "validate" {
    Write-Host "Hotfix 10.35 validado: migration, controller, serviço e UI encontrados."
  }
  "db" {
    Push-Location $Root
    try {
      npx supabase db push
      if ($LASTEXITCODE -ne 0) { throw "supabase db push falhou." }
    }
    finally {
      Pop-Location
    }
  }
  "analyze" {
    Invoke-Flutter @("pub", "get")
    Invoke-Flutter @("analyze")
  }
  "run" {
    Invoke-Flutter @("clean")
    Invoke-Flutter @("pub", "get")
    Invoke-Flutter @("run")
  }
  "apk" {
    Invoke-Flutter @("clean")
    Invoke-Flutter @("pub", "get")
    Invoke-Flutter @("build", "apk", "--release")
  }
}
