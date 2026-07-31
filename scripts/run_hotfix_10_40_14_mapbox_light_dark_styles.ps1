param(
  [ValidateSet('driver', 'client')]
  [string]$App = 'driver',
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run',
  [switch]$RepairFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$AppRelativePath = if ($App -eq 'driver') { 'apps\driver_app' } else { 'apps\client_app' }
$AppPath = Join-Path $Root $AppRelativePath
$LightStyle = 'mapbox://styles/mapbox/light-v11'
$DarkStyle = 'mapbox://styles/mapbox/dark-v11'

function Assert-Contains([string]$Path, [string]$Needle) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "Arquivo ausente: $Path" }
  $Text = Get-Content -LiteralPath $Path -Raw
  if (-not $Text.Contains($Needle)) {
    throw "Validação falhou em $Path. Conteúdo ausente: $Needle"
  }
}

function Set-DotEnvValue([string]$Path, [string]$Name, [string]$Value) {
  if (-not (Test-Path -LiteralPath $Path)) { return }
  $Text = Get-Content -LiteralPath $Path -Raw
  $Pattern = "(?m)^" + [regex]::Escape($Name) + "=.*$"
  $Replacement = "$Name=$Value"
  if ([regex]::IsMatch($Text, $Pattern)) {
    $Text = [regex]::Replace($Text, $Pattern, $Replacement)
  }
  else {
    if (-not $Text.EndsWith("`n")) { $Text += "`r`n" }
    $Text += "$Replacement`r`n"
  }
  $Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, $Text, $Utf8NoBom)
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
  $AppEnv = Join-Path $AppPath 'lib\core\config\app_env.dart'
  Assert-Contains $AppEnv $LightStyle
  Assert-Contains $AppEnv $DarkStyle

  if ($App -eq 'driver') {
    $KotlinRoot = Join-Path $AppPath 'android\app\src\main\kotlin\com\insiders\riderxdriver'
    $Styles = Join-Path $KotlinRoot 'RiderXMapStyles.kt'
    Assert-Contains $Styles "const val LIGHT = `"$LightStyle`""
    Assert-Contains $Styles "const val DARK = `"$DarkStyle`""
    Assert-Contains (Join-Path $KotlinRoot 'RiderXEmbeddedFreeDriveMap.kt') 'RiderXMapStyles.forTheme'
    Assert-Contains (Join-Path $KotlinRoot 'RiderXFreeDriveActivity.kt') 'RiderXMapStyles.forTheme'
    Assert-Contains (Join-Path $KotlinRoot 'RiderXNavigationActivity.kt') 'RiderXMapStyles.forTheme'
    Assert-Contains (Join-Path $AppPath 'pubspec.yaml') 'version: 1.0.30+46'
  }
  else {
    Assert-Contains (Join-Path $AppPath 'lib\widgets\mapbox_app_map_view.dart') 'final style = isDark ? AppEnv.mapboxStyleDark : AppEnv.mapboxStyleLight;'
    Assert-Contains (Join-Path $AppPath 'pubspec.yaml') 'version: 1.0.25+40'
  }

  Write-Host "Validação estrutural do Hotfix 10.40.14 ($App): OK" -ForegroundColor Green
}

Write-Host "RiderX Hotfix 10.40.14 - Mapbox Light/Dark ($App)" -ForegroundColor Cyan

# Garante que instalações já existentes não continuem sobrescrevendo o código
# com navigation-day/navigation-night por meio do arquivo .env local.
Set-DotEnvValue (Join-Path $AppPath '.env') 'MAPBOX_STYLE_LIGHT' $LightStyle
Set-DotEnvValue (Join-Path $AppPath '.env') 'MAPBOX_STYLE_DARK' $DarkStyle
if ($App -eq 'driver') {
  Set-DotEnvValue (Join-Path $AppPath '.env') 'MAPBOX_NAVIGATION_STYLE_LIGHT' $LightStyle
  Set-DotEnvValue (Join-Path $AppPath '.env') 'MAPBOX_NAVIGATION_STYLE_DARK' $DarkStyle
}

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
