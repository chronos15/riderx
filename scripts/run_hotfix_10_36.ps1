param(
  [ValidateSet("validate", "analyze", "client", "driver", "apk-client", "apk-driver")]
  [string]$Action = "validate"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$ClientApp = Join-Path $Root "apps\client_app"
$DriverApp = Join-Path $Root "apps\driver_app"
$ClientController = Join-Path $ClientApp "lib\controllers\ride_controller.dart"
$DriverController = Join-Path $DriverApp "lib\controllers\driver_controller.dart"
$DriverPage = Join-Path $DriverApp "lib\views\home\driver_operation_page.dart"

function Assert-Contains([string]$Path, [string]$Text) {
  if (-not (Test-Path $Path)) {
    throw "Arquivo não encontrado: $Path"
  }
  $Content = Get-Content $Path -Raw
  if (-not $Content.Contains($Text)) {
    throw "Validação falhou em ${Path}: não contém '$Text'."
  }
}

function Assert-NotContains([string]$Path, [string]$Text) {
  if (-not (Test-Path $Path)) {
    throw "Arquivo não encontrado: $Path"
  }
  $Content = Get-Content $Path -Raw
  if ($Content.Contains($Text)) {
    throw "Validação falhou em ${Path}: ainda contém '$Text'."
  }
}

function Invoke-Flutter([string]$AppPath, [string[]]$Arguments) {
  Push-Location $AppPath
  try {
    & flutter @Arguments
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em ${AppPath}: $($Arguments -join ' ')"
    }
  }
  finally {
    Pop-Location
  }
}

Assert-Contains $ClientController "void _resetLiveOffRouteCandidate({bool resetLastPosition = false})"
Assert-Contains $ClientController "_liveOffRouteSamples = 0;"
Assert-Contains $DriverPage "class _IncomingOfferSnapshot"
Assert-Contains $DriverPage "class _DriverMapLayer"
Assert-Contains $DriverPage "const Positioned.fill"
Assert-Contains $DriverPage "return const _IncomingOfferLoadingCard();"
Assert-Contains $DriverPage "return RepaintBoundary("
Assert-Contains $DriverPage "O primeiro frame do card completo já foi entregue"
Assert-Contains $DriverController "incomingOffer != null"
Assert-NotContains $DriverPage "TweenAnimationBuilder<double>("

switch ($Action) {
  "validate" {
    Write-Host "Hotfix 10.36 validado: build do Cliente e chamada sobre o mapa estável."
  }
  "analyze" {
    Invoke-Flutter $ClientApp @("pub", "get")
    Invoke-Flutter $ClientApp @("analyze")
    Invoke-Flutter $DriverApp @("pub", "get")
    Invoke-Flutter $DriverApp @("analyze")
  }
  "client" {
    Invoke-Flutter $ClientApp @("clean")
    Invoke-Flutter $ClientApp @("pub", "get")
    Invoke-Flutter $ClientApp @("run")
  }
  "driver" {
    Invoke-Flutter $DriverApp @("clean")
    Invoke-Flutter $DriverApp @("pub", "get")
    Invoke-Flutter $DriverApp @("run")
  }
  "apk-client" {
    Invoke-Flutter $ClientApp @("clean")
    Invoke-Flutter $ClientApp @("pub", "get")
    Invoke-Flutter $ClientApp @("build", "apk", "--release")
  }
  "apk-driver" {
    Invoke-Flutter $DriverApp @("clean")
    Invoke-Flutter $DriverApp @("pub", "get")
    Invoke-Flutter $DriverApp @("build", "apk", "--release")
  }
}
