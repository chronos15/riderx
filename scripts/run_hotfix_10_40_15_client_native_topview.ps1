param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run',
  [switch]$RepairFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$AppPath = Join-Path $Root 'apps\client_app'

function Assert-Contains([string]$Path, [string]$Needle) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "Arquivo ausente: $Path" }
  $Text = Get-Content -LiteralPath $Path -Raw
  if (-not $Text.Contains($Needle)) {
    throw "Validação falhou em $Path. Conteúdo ausente: $Needle"
  }
}

function Stop-GradleDaemon {
  $Wrapper = Join-Path $AppPath 'android\gradlew.bat'
  if (-not (Test-Path -LiteralPath $Wrapper)) { return }
  Push-Location (Join-Path $AppPath 'android')
  try { & .\gradlew.bat --stop | Out-Null }
  catch { Write-Warning 'Não foi possível encerrar o daemon do Gradle.' }
  finally { Pop-Location }
}

function Remove-PathSafely([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return }
  for ($Attempt = 1; $Attempt -le 5; $Attempt++) {
    try {
      Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
      return
    }
    catch [System.IO.DirectoryNotFoundException] { return }
    catch [System.Management.Automation.ItemNotFoundException] { return }
    catch {
      if (-not (Test-Path -LiteralPath $Path)) { return }
      Start-Sleep -Milliseconds (300 * $Attempt)
    }
  }
  try { & cmd.exe /d /c "rd /s /q `"$Path`"" 2>$null | Out-Null } catch { }
  if (Test-Path -LiteralPath $Path) {
    Write-Warning "A pasta permaneceu bloqueada: $Path"
  }
}

function Invoke-FvmFlutter([string[]]$Arguments) {
  & fvm flutter @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

function Invoke-Validation {
  & python (Join-Path $PSScriptRoot 'verify_hotfix_10_40_15.py') $Root
  if ($LASTEXITCODE -ne 0) {
    throw 'A validação estrutural do Hotfix 10.40.15 falhou.'
  }

  Assert-Contains `
    (Join-Path $AppPath 'lib\views\home\client_home_page.dart') `
    'NativeDriverTrackingMap('
  Assert-Contains `
    (Join-Path $AppPath 'lib\widgets\native_driver_tracking_map.dart') `
    "'automaticRecentering': false"
  Assert-Contains `
    (Join-Path $AppPath 'android\app\src\main\kotlin\com\insiders\riderx\RiderXClientRideMap.kt') `
    'NavigationLocationProvider()'
  Assert-Contains `
    (Join-Path $AppPath 'android\app\src\main\kotlin\com\insiders\riderx\RiderXClientRideMap.kt') `
    'mapbox_navigation_puck_icon'
  Assert-Contains `
    (Join-Path $AppPath 'pubspec.yaml') `
    'version: 1.0.26+41'

  Write-Host 'Validação estrutural do Hotfix 10.40.15: OK' -ForegroundColor Green
}

Write-Host 'RiderX Hotfix 10.40.15 - Cliente nativo TOP view' -ForegroundColor Cyan
Invoke-Validation
if ($Action -eq 'validate') { exit 0 }

if ($RepairFvm) {
  try { & dart pub global deactivate fvm | Out-Null } catch { }
  & dart pub global activate fvm
  if ($LASTEXITCODE -ne 0) { throw 'Não foi possível reinstalar o FVM.' }
}

Stop-GradleDaemon
Push-Location $AppPath
try {
  Remove-PathSafely (Join-Path $AppPath '.dart_tool')
  Remove-PathSafely (Join-Path $AppPath 'build')
  Remove-PathSafely (Join-Path $AppPath 'android\.gradle')
  Remove-PathSafely (Join-Path $AppPath 'android\app\build')

  Invoke-FvmFlutter @('clean')
  Invoke-FvmFlutter @('pub', 'get')

  if ($Action -eq 'clean') { exit 0 }
  if ($Action -eq 'apk-debug') {
    Invoke-FvmFlutter @('build', 'apk', '--debug')
    Write-Host "APK gerado em $AppPath\build\app\outputs\flutter-apk\app-debug.apk" -ForegroundColor Green
    exit 0
  }

  Invoke-FvmFlutter @('run')
}
finally {
  Pop-Location
}
