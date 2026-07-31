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

Write-Host "RiderX Hotfix 10.40.16 - UI clean acompanhamento Cliente"

$HomeFile = Join-Path $AppPath "lib\views\home\client_home_page.dart"
if (-not (Test-Path $HomeFile)) {
  throw "Arquivo ausente: $HomeFile"
}

$Content = Get-Content -LiteralPath $HomeFile -Raw
$RequiredTokens = @(
  "_RideTrackingMetricsCard",
  "_CompactDriverTrackingCard",
  "_ActiveRideDetailsSheet",
  "showCompactTrackingUi",
  "_showActiveRideDetails"
)
foreach ($Token in $RequiredTokens) {
  if (-not $Content.Contains($Token)) {
    throw "Hotfix incompleto. Token ausente: $Token"
  }
}

if ($Action -eq "validate") {
  Write-Host "Validacao estrutural concluida."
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
