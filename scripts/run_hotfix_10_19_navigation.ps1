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
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter @Arguments
    } else {
      & flutter @Arguments
    }
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em $AppPath: $($Arguments -join ' ')"
    }
  }
  finally {
    Pop-Location
  }
}

foreach ($App in @("apps\client_app", "apps\driver_app")) {
  Write-Host "[10.19] Atualizando $App..." -ForegroundColor Cyan
  Invoke-Flutter $App @("clean")
  Invoke-Flutter $App @("pub", "get")
}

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
    Write-Host "[10.19] Apps preparados. Não há db push nem deploy de Edge Functions." -ForegroundColor Green
  }
}
