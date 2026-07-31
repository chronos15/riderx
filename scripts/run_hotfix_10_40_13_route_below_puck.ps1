param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run',
  [switch]$RepairFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$AppPath = Join-Path $Root 'apps\driver_app'

function Assert-Contains([string]$Path, [string]$Needle) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "Arquivo ausente: $Path" }
  $Text = Get-Content -LiteralPath $Path -Raw
  if (-not $Text.Contains($Needle)) {
    throw "Validação falhou em $Path. Conteúdo ausente: $Needle"
  }
}

function Assert-Count([string]$Path, [string]$Needle, [int]$Expected) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "Arquivo ausente: $Path" }
  $Text = Get-Content -LiteralPath $Path -Raw
  $Actual = ([regex]::Matches($Text, [regex]::Escape($Needle))).Count
  if ($Actual -ne $Expected) {
    throw "Validação falhou em $Path. '$Needle' aparece $Actual vez(es); esperado: $Expected."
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
  $NativeMap = Join-Path $AppPath 'android\app\src\main\kotlin\com\insiders\riderxdriver\RiderXEmbeddedFreeDriveMap.kt'
  $FlutterMap = Join-Path $AppPath 'lib\widgets\mapbox_app_map_view.dart'
  $Pubspec = Join-Path $AppPath 'pubspec.yaml'

  Assert-Contains $NativeMap 'LocationComponentConstants.LOCATION_INDICATOR_LAYER'
  Assert-Contains $NativeMap 'belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER'
  Assert-Contains $NativeMap 'keepLayerBelowNativePuck(routeLayerId)'
  Assert-Contains $NativeMap 'LayerPosition(null, puckLayerId, null)'
  Assert-Contains $FlutterMap "_nativePuckLayerId = 'mapbox-location-indicator-layer'"
  Assert-Contains $FlutterMap '_preferNativePuckAsRouteAnchor(map)'
  Assert-Contains $Pubspec 'version: 1.0.29+45'
  Assert-Count $NativeMap 'private fun keepLayerBelowNativePuck' 1

  Write-Host 'Validação estrutural do Hotfix 10.40.13: OK' -ForegroundColor Green
}

Write-Host 'RiderX Hotfix 10.40.13 - polyline abaixo do puck' -ForegroundColor Cyan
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
