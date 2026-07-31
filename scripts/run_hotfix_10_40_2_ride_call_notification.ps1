param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root 'apps\driver_app'

function Remove-PathIfExists([string]$Path) {
  if (Test-Path $Path) {
    Remove-Item -Recurse -Force $Path
    Write-Host "Removido: $Path" -ForegroundColor DarkGray
  }
}

Write-Host 'RiderX Hotfix 10.40.2 - chamada por notificacao Android' -ForegroundColor Cyan

# ZIPs aplicados por cima de etapas antigas não apagam arquivos. As duas
# pastas abaixo continham MainActivity com o package atual e causavam a
# redeclaration exibida pelo compilador Kotlin.
Remove-PathIfExists (Join-Path $App 'android\app\src\main\kotlin\com\example\uber_driver_app')
Remove-PathIfExists (Join-Path $App 'android\app\src\main\kotlin\io\ridex\uber_driver_app')
Remove-PathIfExists (Join-Path $App 'android\app\src\main\kotlin\com\insiders\ridexdriver')

Push-Location $App
try {
  if (Test-Path '.\android\gradlew.bat') {
    Push-Location '.\android'
    try { & .\gradlew.bat --stop | Out-Null } catch { }
    finally { Pop-Location }
  }

  Remove-PathIfExists (Join-Path $App '.dart_tool')
  Remove-PathIfExists (Join-Path $App 'build')
  Remove-PathIfExists (Join-Path $App 'android\.gradle')
  Remove-PathIfExists (Join-Path $App 'android\app\build')

  & fvm flutter clean
  if ($LASTEXITCODE -ne 0) { throw 'flutter clean falhou.' }

  & fvm flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'flutter pub get falhou.' }

  if ($Action -eq 'clean') {
    Write-Host 'Limpeza concluida.' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'validate') {
    & fvm flutter analyze
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze falhou.' }
    & fvm flutter test
    if ($LASTEXITCODE -ne 0) { throw 'flutter test falhou.' }
    Write-Host 'Validacao concluida.' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'apk-debug') {
    & fvm flutter build apk --debug
    if ($LASTEXITCODE -ne 0) { throw 'Build do APK debug falhou.' }
    Write-Host 'APK: apps\driver_app\build\app\outputs\flutter-apk\app-debug.apk' -ForegroundColor Green
    exit 0
  }

  & fvm flutter run
  if ($LASTEXITCODE -ne 0) { throw 'flutter run falhou.' }
}
finally {
  Pop-Location
}
