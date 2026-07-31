param(
  [string]$ProjectRef = "cfrhwerykoipspvuxsvh",
  [ValidateSet("none", "client", "driver", "apk")]
  [string]$FlutterAction = "none"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "[10.18] Vinculando Supabase..." -ForegroundColor Cyan
npx supabase link --project-ref $ProjectRef

Write-Host "[10.18] Aplicando migration 029..." -ForegroundColor Cyan
npx supabase db push

Write-Host "[10.18] Publicando route_directions..." -ForegroundColor Cyan
npx supabase functions deploy route_directions --project-ref $ProjectRef
npx supabase functions deploy update_driver_location --project-ref $ProjectRef

function Invoke-Flutter([string]$AppPath, [string[]]$Arguments) {
  Push-Location (Join-Path $Root $AppPath)
  try {
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter @Arguments
    } else {
      & flutter @Arguments
    }
    if ($LASTEXITCODE -ne 0) { throw "Flutter falhou em $AppPath." }
  }
  finally {
    Pop-Location
  }
}

foreach ($App in @("apps\client_app", "apps\driver_app")) {
  Write-Host "[10.18] Atualizando dependências de $App..." -ForegroundColor Cyan
  Invoke-Flutter $App @("clean")
  Invoke-Flutter $App @("pub", "get")
}

switch ($FlutterAction) {
  "client" { Invoke-Flutter "apps\client_app" @("run") }
  "driver" { Invoke-Flutter "apps\driver_app" @("run") }
  "apk" {
    Invoke-Flutter "apps\client_app" @("build", "apk", "--release")
    Invoke-Flutter "apps\driver_app" @("build", "apk", "--release")
  }
  default {
    Write-Host "[10.18] Backend publicado e apps preparados. Use -FlutterAction client, driver ou apk." -ForegroundColor Green
  }
}
