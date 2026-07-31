param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run',
  [switch]$RepairFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root 'apps\driver_app'

function Stop-GradleDaemon {
  $GradleWrapper = Join-Path $App 'android\gradlew.bat'
  if (-not (Test-Path -LiteralPath $GradleWrapper)) { return }
  Push-Location (Join-Path $App 'android')
  try { & .\gradlew.bat --stop | Out-Null }
  catch { Write-Warning 'Não foi possível encerrar o daemon do Gradle; a limpeza continuará.' }
  finally { Pop-Location }
}

function Remove-PathSafely([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return }
  for ($Attempt = 1; $Attempt -le 5; $Attempt++) {
    try {
      Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
      Write-Host "Removido: $Path" -ForegroundColor DarkGray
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

function Assert-Contains([string]$Path, [string]$Needle) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "Arquivo ausente: $Path" }
  $Text = Get-Content -LiteralPath $Path -Raw
  if (-not $Text.Contains($Needle)) {
    throw "Validação falhou em $Path. Conteúdo ausente: $Needle"
  }
}

function Assert-NotContains([string]$Path, [string]$Needle) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "Arquivo ausente: $Path" }
  $Text = Get-Content -LiteralPath $Path -Raw
  if ($Text.Contains($Needle)) {
    throw "Validação falhou em $Path. Conteúdo antigo encontrado: $Needle"
  }
}

function Invoke-StructuralValidation {
  $Kotlin = Join-Path $App 'android\app\src\main\kotlin\com\insiders\riderxdriver\RiderXEmbeddedFreeDriveMap.kt'
  $Dart = Join-Path $App 'lib\widgets\native_free_drive_navigation_map.dart'
  $Styles = Join-Path $App 'android\app\src\main\res\values\styles.xml'
  $NightStyles = Join-Path $App 'android\app\src\main\res\values-night\styles.xml'
  $Pubspec = Join-Path $App 'pubspec.yaml'

  Assert-Contains $Kotlin 'private var buildings3DController: RiderXMap3DBuildingsController? = null'
  Assert-Contains $Kotlin 'readArgumentState(initialArguments)'
  Assert-Contains $Kotlin 'if (!mapConfigured) return'
  Assert-NotContains $Kotlin 'private lateinit var buildings3DController'
  Assert-NotContains $Kotlin 'applyArguments(initialArguments, reloadStyle = false)'
  Assert-Contains $Dart 'Timer? _loadingWatchdog'
  Assert-Contains $Dart 'Duration(seconds: 20)'
  Assert-Contains $Styles 'Theme.MaterialComponents.Light.NoActionBar'
  Assert-Contains $NightStyles 'Theme.MaterialComponents.DayNight.NoActionBar'
  Assert-Contains $Pubspec 'version: 1.0.27+43'

  Write-Host 'Validação estrutural do Hotfix 10.40.11: OK' -ForegroundColor Green
}

function Invoke-FvmFlutter([string[]]$Arguments) {
  & fvm flutter @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

Write-Host 'RiderX Hotfix 10.40.11 - inicialização do mapa nativo' -ForegroundColor Cyan
Invoke-StructuralValidation

if ($Action -eq 'validate') { exit 0 }

if ($RepairFvm) {
  Write-Host 'Recriando o executável global do FVM com o Dart atual...' -ForegroundColor Yellow
  try { & dart pub global deactivate fvm | Out-Null } catch { }
  & dart pub global activate fvm
  if ($LASTEXITCODE -ne 0) { throw 'Não foi possível reinstalar o FVM.' }
}

Stop-GradleDaemon
Push-Location $App
try {
  Remove-PathSafely (Join-Path $App '.dart_tool')
  Remove-PathSafely (Join-Path $App 'build')
  Remove-PathSafely (Join-Path $App 'android\.gradle')
  Remove-PathSafely (Join-Path $App 'android\app\build')

  Invoke-FvmFlutter -Arguments @('clean')
  Invoke-FvmFlutter -Arguments @('pub', 'get')

  if ($Action -eq 'clean') {
    Write-Host 'Limpeza concluída.' -ForegroundColor Green
    exit 0
  }
  if ($Action -eq 'apk-debug') {
    Invoke-FvmFlutter -Arguments @('build', 'apk', '--debug')
    Write-Host 'APK: apps\driver_app\build\app\outputs\flutter-apk\app-debug.apk' -ForegroundColor Green
    exit 0
  }

  Invoke-FvmFlutter -Arguments @('run')
}
finally {
  Pop-Location
}
