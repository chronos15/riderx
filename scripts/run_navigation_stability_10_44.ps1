param(
  [switch]$SkipFlutter,
  [switch]$SkipAndroidUnitTests,
  [switch]$SkipPreviousContracts
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$ArtifactDir = Join-Path $Root 'artifacts\navigation_stability'
New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
$StartedAt = Get-Date

function Invoke-Checked {
  param([string]$Label, [scriptblock]$Command)
  Write-Host "`n== $Label ==" -ForegroundColor Cyan
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "$Label falhou com exit code $LASTEXITCODE." }
}

try {
  Invoke-Checked 'Validação estrutural 10.44' {
    python .\scripts\verify_stage_10_44.py --enforce-preserved
  }

  if (-not $SkipPreviousContracts) {
    Invoke-Checked 'Contratos da Etapa 10.43' {
      powershell -ExecutionPolicy Bypass -File .\scripts\run_regression_10_43.ps1 `
        -Mode contracts -SkipFlutter -SkipAdmin
    }
  }

  if (-not $SkipFlutter) {
    Invoke-Checked 'Flutter tests Cliente' {
      Push-Location .\apps\client_app
      try {
        if (Test-Path .\pubspec.lock) { flutter pub get --enforce-lockfile } else { flutter pub get }
        if ($LASTEXITCODE -ne 0) { throw 'Falha ao restaurar Cliente.' }
        flutter test --no-pub
      } finally { Pop-Location }
    }
    Invoke-Checked 'Flutter tests Motorista' {
      Push-Location .\apps\driver_app
      try {
        if (Test-Path .\pubspec.lock) { flutter pub get --enforce-lockfile } else { flutter pub get }
        if ($LASTEXITCODE -ne 0) { throw 'Falha ao restaurar Motorista.' }
        flutter test --no-pub
      } finally { Pop-Location }
    }
  }

  if (-not $SkipAndroidUnitTests) {
    Invoke-Checked 'Android unit tests Cliente' {
      Push-Location .\apps\client_app\android
      try { .\gradlew.bat app:testDebugUnitTest --no-daemon } finally { Pop-Location }
    }
    Invoke-Checked 'Android unit tests Motorista' {
      Push-Location .\apps\driver_app\android
      try { .\gradlew.bat app:testDebugUnitTest --no-daemon } finally { Pop-Location }
    }
  }

  [ordered]@{
    stage = '10.44'
    status = 'passed'
    startedAt = $StartedAt.ToString('o')
    finishedAt = (Get-Date).ToString('o')
  } | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 (Join-Path $ArtifactDir 'LAST_RUN.json')
  Write-Host "`nEtapa 10.44 validada sem falhas." -ForegroundColor Green
}
catch {
  [ordered]@{
    stage = '10.44'
    status = 'failed'
    startedAt = $StartedAt.ToString('o')
    finishedAt = (Get-Date).ToString('o')
    error = $_.Exception.Message
  } | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 (Join-Path $ArtifactDir 'LAST_RUN.json')
  throw
}
