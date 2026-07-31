param(
  [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
  [ValidateSet("structure", "analyze", "kotlin", "apk", "all")]
  [string]$Action = "all"
)

$ErrorActionPreference = "Stop"
$ProjectRoot = (Resolve-Path $ProjectRoot).Path
$DriverApp = Join-Path $ProjectRoot "apps\driver_app"
$Android = Join-Path $DriverApp "android"
$Artifacts = Join-Path $ProjectRoot "artifacts\validation"
New-Item -ItemType Directory -Force -Path $Artifacts | Out-Null

function Invoke-Checked([string]$Label, [scriptblock]$Command) {
  Write-Host "`n== ${Label} =="
  & $Command
  if ($LASTEXITCODE -ne 0) {
    throw "Falha em ${Label}. Código: $LASTEXITCODE"
  }
}

function Require-Command([string]$Name) {
  if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
    throw "Comando obrigatório não encontrado: ${Name}"
  }
}

$Verifier = Join-Path $ProjectRoot "scripts\verify_hotfix_10_40_31.py"
if (-not (Test-Path $Verifier -PathType Leaf)) {
  throw "Validador estrutural ausente: ${Verifier}"
}
Require-Command "python"
Invoke-Checked "Validação estrutural" { python $Verifier 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "structure.log") }

if ($Action -eq "structure") { exit 0 }
Require-Command "flutter"

if ($Action -in @("analyze", "all")) {
  if (Test-Path (Join-Path $ProjectRoot "pubspec.yaml")) {
    Push-Location $ProjectRoot
    try {
      Invoke-Checked "flutter pub get (raiz)" { flutter pub get 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "root_pub_get.log") }
      Invoke-Checked "flutter analyze (raiz)" { flutter analyze 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "root_analyze.log") }
    } finally { Pop-Location }
  }

  Push-Location $DriverApp
  try {
    Invoke-Checked "flutter clean (driver_app)" { flutter clean 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "driver_clean.log") }
    Invoke-Checked "flutter pub get (driver_app)" { flutter pub get 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "driver_pub_get.log") }
    Invoke-Checked "flutter analyze (driver_app)" { flutter analyze 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "driver_analyze.log") }
  } finally { Pop-Location }
}

if ($Action -in @("kotlin", "all")) {
  Push-Location $Android
  try {
    Invoke-Checked "compileDebugKotlin" { .\gradlew.bat :app:compileDebugKotlin --stacktrace 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "compile_debug_kotlin.log") }
  } finally { Pop-Location }
}

if ($Action -in @("apk", "all")) {
  Push-Location $DriverApp
  try {
    Invoke-Checked "flutter build apk --debug" { flutter build apk --debug 2>&1 | Tee-Object -FilePath (Join-Path $Artifacts "build_apk_debug.log") }
  } finally { Pop-Location }
}

Write-Host "`nValidação concluída. Logs: ${Artifacts}"
