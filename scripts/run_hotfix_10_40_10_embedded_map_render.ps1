param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run',
  [switch]$RepairFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root 'apps\driver_app'
$Verifier = Join-Path $PSScriptRoot 'verify_hotfix_10_40_10.py'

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

function Invoke-FvmFlutter([string[]]$Arguments) {
  & fvm flutter @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

Write-Host 'RiderX Hotfix 10.40.10 - renderizacao do mapa embutido' -ForegroundColor Cyan

if (-not (Test-Path -LiteralPath $Verifier)) { throw "Validador ausente: $Verifier" }
& python $Verifier
if ($LASTEXITCODE -ne 0) { throw 'Validação estrutural do Hotfix 10.40.10 falhou.' }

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
  if ($Action -eq 'validate') {
    Invoke-FvmFlutter -Arguments @('analyze')
    Write-Host 'Validação concluída.' -ForegroundColor Green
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
