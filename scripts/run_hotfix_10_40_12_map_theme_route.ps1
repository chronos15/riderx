param(
  [ValidateSet('driver', 'client')]
  [string]$App = 'driver',
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run',
  [switch]$RepairFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$AppPath = if ($App -eq 'driver') {
  Join-Path $Root 'apps\driver_app'
} else {
  Join-Path $Root 'apps\client_app'
}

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
  $DriverMain = Join-Path $Root 'apps\driver_app\android\app\src\main\kotlin\com\insiders\riderxdriver\MainActivity.kt'
  $DriverMap = Join-Path $Root 'apps\driver_app\android\app\src\main\kotlin\com\insiders\riderxdriver\RiderXEmbeddedFreeDriveMap.kt'
  $DriverDart = Join-Path $Root 'apps\driver_app\lib\widgets\native_free_drive_navigation_map.dart'
  $ClientMap = Join-Path $Root 'apps\client_app\lib\widgets\mapbox_app_map_view.dart'

  Assert-Contains $DriverMain 'class MainActivity : FlutterFragmentActivity()'
  Assert-Contains $DriverMap 'mapView.setViewTreeLifecycleOwner(lifecycleOwner)'
  Assert-Contains $DriverMap 'createDestinationPinBitmap'
  Assert-Contains $DriverMap 'Color.rgb(242, 112, 22)'
  Assert-Contains $ClientMap '0xFF603AF3'
  Assert-Contains $ClientMap '0xFFFFB020'
  Assert-Contains $ClientMap '_buildDestinationPin'
  Assert-Count $DriverDart 'void dispose()' 1

  Write-Host 'Validação estrutural do Hotfix 10.40.12: OK' -ForegroundColor Green
}

Write-Host "RiderX Hotfix 10.40.12 - $App" -ForegroundColor Cyan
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
