param(
  [ValidateSet("none", "client", "driver", "apk")]
  [string]$FlutterAction = "none"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Invoke-FlutterCommand {
  param(
    [Parameter(Mandatory = $true)][string]$AppPath,
    [Parameter(Mandatory = $true)][string[]]$Arguments
  )

  Push-Location (Join-Path $Root $AppPath)
  try {
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter @Arguments
    } elseif (Get-Command flutter -ErrorAction SilentlyContinue) {
      & flutter @Arguments
    } else {
      throw "Flutter/FVM não encontrado no PATH."
    }

    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em ${AppPath}: $($Arguments -join ' ')"
    }
  }
  finally {
    Pop-Location
  }
}

Write-Host "Preparando app Cliente..." -ForegroundColor Cyan
Invoke-FlutterCommand -AppPath "apps/client_app" -Arguments @("clean")
Invoke-FlutterCommand -AppPath "apps/client_app" -Arguments @("pub", "get")

Write-Host "Preparando app Motorista..." -ForegroundColor Cyan
Invoke-FlutterCommand -AppPath "apps/driver_app" -Arguments @("clean")
Invoke-FlutterCommand -AppPath "apps/driver_app" -Arguments @("pub", "get")

switch ($FlutterAction) {
  "client" {
    Invoke-FlutterCommand -AppPath "apps/client_app" -Arguments @("run")
  }
  "driver" {
    Invoke-FlutterCommand -AppPath "apps/driver_app" -Arguments @("run")
  }
  "apk" {
    Invoke-FlutterCommand -AppPath "apps/client_app" -Arguments @("build", "apk", "--release")
    Invoke-FlutterCommand -AppPath "apps/driver_app" -Arguments @("build", "apk", "--release")
  }
  default {
    Write-Host "Dependências atualizadas. Use -FlutterAction client, driver ou apk quando necessário." -ForegroundColor Green
  }
}
