param(
  [ValidateSet("client", "driver", "both")]
  [string]$App = "both",

  [ValidateSet("validate", "run", "apk-debug")]
  [string]$Action = "validate",

  [switch]$RepairFvm
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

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

function Invoke-FvmFlutter([string]$AppPath, [string[]]$Arguments) {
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

function Stop-Gradle([string]$AppPath) {
  $AndroidPath = Join-Path $AppPath "android"
  if (-not (Test-Path $AndroidPath)) { return }

  Push-Location $AndroidPath
  try {
    if (Test-Path ".\gradlew.bat") {
      & .\gradlew.bat --stop | Out-Null
    }
  } finally {
    Pop-Location
  }
}

function Prepare-App([string]$AppPath) {
  Stop-Gradle $AppPath

  Remove-PathSafely (Join-Path $AppPath ".dart_tool")
  Remove-PathSafely (Join-Path $AppPath "build")
  Remove-PathSafely (Join-Path $AppPath "android\.gradle")
  Remove-PathSafely (Join-Path $AppPath "android\app\build")

  if ($RepairFvm) {
    Invoke-FvmFlutter $AppPath @("precache", "--android")
  }

  Invoke-FvmFlutter $AppPath @("clean")
  Invoke-FvmFlutter $AppPath @("pub", "get")
}

Write-Host "RiderX Hotfix 10.40.18 - busca clean Cliente e Motorista"

& python (Join-Path $PSScriptRoot "verify_hotfix_10_40_18.py")
if ($LASTEXITCODE -ne 0) {
  throw "Validacao estrutural do Hotfix 10.40.18 falhou."
}

if ($Action -eq "validate") {
  exit 0
}

if ($Action -eq "run" -and $App -eq "both") {
  throw "Para executar no dispositivo, escolha -App client ou -App driver."
}

$Targets = @()
if ($App -eq "client" -or $App -eq "both") {
  $Targets += [PSCustomObject]@{
    Name = "Cliente"
    Path = Join-Path $Root "apps\client_app"
  }
}
if ($App -eq "driver" -or $App -eq "both") {
  $Targets += [PSCustomObject]@{
    Name = "Motorista"
    Path = Join-Path $Root "apps\driver_app"
  }
}

foreach ($Target in $Targets) {
  Write-Host "Preparando app $($Target.Name)..."
  Prepare-App $Target.Path

  if ($Action -eq "apk-debug") {
    Invoke-FvmFlutter $Target.Path @("build", "apk", "--debug")
  } else {
    Invoke-FvmFlutter $Target.Path @("run")
  }
}
