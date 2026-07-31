param(
  [ValidateSet("validate", "run", "apk-debug")]
  [string]$Action = "run",
  [switch]$RepairFvm
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$AppPath = Join-Path $Root "apps\client_app"

function Remove-PathSafely([string]$Path) {
  if (-not (Test-Path $Path)) { return }
  for ($attempt = 1; $attempt -le 4; $attempt++) {
    try {
      Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
      return
    } catch {
      if (-not (Test-Path $Path)) { return }
      Start-Sleep -Milliseconds (250 * $attempt)
    }
  }
  cmd /c "rd /s /q `"$Path`"" | Out-Null
}

function Invoke-FvmFlutter([string[]]$Arguments) {
  Push-Location $AppPath
  try {
    & fvm flutter @Arguments
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter falhou: $($Arguments -join ' ')"
    }
  } finally {
    Pop-Location
  }
}

Write-Host "RiderX Hotfix 10.40.17 - cards glass e Safe Area Cliente"

& python (Join-Path $PSScriptRoot "verify_hotfix_10_40_17.py")
if ($LASTEXITCODE -ne 0) {
  throw "Validacao estrutural do Hotfix 10.40.17 falhou."
}

if ($Action -eq "validate") {
  exit 0
}

Push-Location (Join-Path $AppPath "android")
try {
  if (Test-Path ".\gradlew.bat") {
    & .\gradlew.bat --stop | Out-Null
  }
} finally {
  Pop-Location
}

Remove-PathSafely (Join-Path $AppPath ".dart_tool")
Remove-PathSafely (Join-Path $AppPath "build")
Remove-PathSafely (Join-Path $AppPath "android\.gradle")
Remove-PathSafely (Join-Path $AppPath "android\app\build")

if ($RepairFvm) {
  Push-Location $AppPath
  try {
    & fvm flutter precache --android
    if ($LASTEXITCODE -ne 0) { throw "Falha ao reparar cache FVM." }
  } finally {
    Pop-Location
  }
}

Invoke-FvmFlutter @("clean")
Invoke-FvmFlutter @("pub", "get")

if ($Action -eq "apk-debug") {
  Invoke-FvmFlutter @("build", "apk", "--debug")
} else {
  Invoke-FvmFlutter @("run")
}
