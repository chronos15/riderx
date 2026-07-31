param(
  [ValidateSet("client", "driver", "admin", "both")]
  [string]$App = "both",

  [ValidateSet("validate", "run", "apk-debug", "build")]
  [string]$Action = "validate"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "RiderX Hotfix 10.40.21 - ícones Android/iOS e favicon Admin"

$Python = Get-Command python -ErrorAction SilentlyContinue
if (-not $Python) {
  $Python = Get-Command py -ErrorAction SilentlyContinue
}
if (-not $Python) {
  throw "Python não encontrado para executar a validação estrutural."
}

if ($Python.Name -eq "py.exe" -or $Python.Name -eq "py") {
  & $Python.Source -3 ".\scripts\verify_hotfix_10_40_21.py"
} else {
  & $Python.Source ".\scripts\verify_hotfix_10_40_21.py"
}
if ($LASTEXITCODE -ne 0) {
  throw "Validação estrutural do Hotfix 10.40.21 falhou."
}

if ($Action -eq "validate") {
  exit 0
}

function Invoke-Flutter([string]$Path, [string[]]$Arguments) {
  Push-Location (Join-Path $Root $Path)
  try {
    & fvm flutter @Arguments
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou em ${Path}: $($Arguments -join ' ')"
    }
  } finally {
    Pop-Location
  }
}

if ($App -eq "admin") {
  Push-Location (Join-Path $Root "apps\admin_panel")
  try {
    if (-not (Test-Path ".\node_modules")) {
      npm install
      if ($LASTEXITCODE -ne 0) { throw "npm install falhou." }
    }
    if ($Action -eq "run") {
      npm run dev
    } else {
      npm run build
    }
    if ($LASTEXITCODE -ne 0) { throw "Comando do painel Admin falhou." }
  } finally {
    Pop-Location
  }
  exit 0
}

$Targets = @()
if ($App -eq "client" -or $App -eq "both") { $Targets += "apps\client_app" }
if ($App -eq "driver" -or $App -eq "both") { $Targets += "apps\driver_app" }

foreach ($Target in $Targets) {
  if ($Action -eq "run") {
    Invoke-Flutter $Target @("run")
  } elseif ($Action -eq "apk-debug") {
    Invoke-Flutter $Target @("build", "apk", "--debug")
  } else {
    Invoke-Flutter $Target @("build", "apk", "--debug")
  }
}
