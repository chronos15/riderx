param(
  [ValidateSet("none", "client", "driver", "apk")]
  [string]$FlutterAction = "none"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Invoke-Flutter([string]$AppPath, [string[]]$Arguments) {
  Push-Location (Join-Path $Root $AppPath)
  try {
    & fvm flutter @Arguments
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em ${AppPath}: $($Arguments -join ' ')"
    }
  }
  finally {
    Pop-Location
  }
}

Write-Host "Preparando Hotfix 10.24..." -ForegroundColor Cyan
Invoke-Flutter "apps\client_app" @("clean")
Invoke-Flutter "apps\client_app" @("pub", "get")
Invoke-Flutter "apps\driver_app" @("clean")
Invoke-Flutter "apps\driver_app" @("pub", "get")

switch ($FlutterAction) {
  "client" {
    Invoke-Flutter "apps\client_app" @("run")
  }
  "driver" {
    Invoke-Flutter "apps\driver_app" @("run")
  }
  "apk" {
    Invoke-Flutter "apps\client_app" @("build", "apk", "--release")
    Invoke-Flutter "apps\driver_app" @("build", "apk", "--release")
  }
  default {
    Write-Host "Dependências atualizadas. Use -FlutterAction client, driver ou apk." -ForegroundColor Green
  }
}
