param(
  [ValidateSet("none", "driver", "apk")]
  [string]$FlutterAction = "none"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$AppPath = Join-Path $Root "apps\driver_app"

function Invoke-Flutter([string[]]$Arguments) {
  Push-Location $AppPath
  try {
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter @Arguments
    }
    else {
      & flutter @Arguments
    }

    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em ${AppPath}: $($Arguments -join ' ')"
    }
  }
  finally {
    Pop-Location
  }
}

Write-Host "[10.22.1] Limpando e atualizando o app Motorista..." -ForegroundColor Cyan
Invoke-Flutter @("clean")
Invoke-Flutter @("pub", "get")

switch ($FlutterAction) {
  "driver" {
    Invoke-Flutter @("run")
  }
  "apk" {
    Invoke-Flutter @("build", "apk", "--release")
  }
  default {
    Write-Host "[10.22.1] App Motorista preparado." -ForegroundColor Green
  }
}
