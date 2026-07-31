param(
  [ValidateSet("validate", "run", "apk-debug")]
  [string]$Action = "validate",

  [switch]$RepairFvm
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$AppPath = Join-Path $Root "apps\driver_app"
$PackageName = "com.insiders.riderxdriver"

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
      throw "Flutter falhou em ${AppPath}: $($Arguments -join ' ')"
    }
  } finally {
    Pop-Location
  }
}

Write-Host "RiderX Hotfix 10.40.22 - reroute nativo e navegação em tempo real"

$Python = Get-Command python -ErrorAction SilentlyContinue
if (-not $Python) { $Python = Get-Command py -ErrorAction SilentlyContinue }
if (-not $Python) { throw "Python não encontrado para executar a validação estrutural." }

if ($Python.Name -eq "py.exe" -or $Python.Name -eq "py") {
  & $Python.Source -3 (Join-Path $PSScriptRoot "verify_hotfix_10_40_22.py")
} else {
  & $Python.Source (Join-Path $PSScriptRoot "verify_hotfix_10_40_22.py")
}
if ($LASTEXITCODE -ne 0) {
  throw "Validação estrutural do Hotfix 10.40.22 falhou."
}

if ($Action -eq "validate") { exit 0 }

# NavigationOptions e observers são inicializados por processo Android.
if (Get-Command adb -ErrorAction SilentlyContinue) {
  try {
    & adb shell am force-stop $PackageName | Out-Null
  } catch {
    Write-Warning "Não foi possível executar force-stop; feche o app manualmente."
  }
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
  Invoke-FvmFlutter @("precache", "--android")
}

Invoke-FvmFlutter @("clean")
Invoke-FvmFlutter @("pub", "get")

if ($Action -eq "apk-debug") {
  Invoke-FvmFlutter @("build", "apk", "--debug")
} else {
  Invoke-FvmFlutter @("run")
}
