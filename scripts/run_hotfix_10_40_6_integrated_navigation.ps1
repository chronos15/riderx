param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root 'apps\driver_app'

function Stop-GradleDaemon {
  $GradleWrapper = Join-Path $App 'android\gradlew.bat'
  if (-not (Test-Path -LiteralPath $GradleWrapper)) { return }

  Push-Location (Join-Path $App 'android')
  try {
    & .\gradlew.bat --stop | Out-Null
  }
  catch {
    Write-Warning 'Não foi possível encerrar o daemon do Gradle; a limpeza continuará.'
  }
  finally {
    Pop-Location
  }
}

function Remove-PathSafely([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return }

  for ($Attempt = 1; $Attempt -le 4; $Attempt++) {
    try {
      Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
      Write-Host "Removido: $Path" -ForegroundColor DarkGray
      return
    }
    catch [System.IO.DirectoryNotFoundException] {
      return
    }
    catch [System.Management.Automation.ItemNotFoundException] {
      return
    }
    catch {
      # Gradle, antivírus ou o próprio Windows podem remover arquivos enquanto
      # o PowerShell percorre a árvore. Se o caminho já sumiu, a limpeza venceu.
      if (-not (Test-Path -LiteralPath $Path)) { return }
      Start-Sleep -Milliseconds (250 * $Attempt)
    }
  }

  # Fallback do Windows para árvores com arquivos mudando durante a exclusão.
  if (Test-Path -LiteralPath $Path) {
    try {
      $QuotedPath = '"' + $Path + '"'
      & cmd.exe /d /c "rd /s /q $QuotedPath" 2>$null | Out-Null
    }
    catch { }
  }

  if (Test-Path -LiteralPath $Path) {
    Write-Warning "Não foi possível remover totalmente $Path. O Flutter continuará e reconstruirá os arquivos necessários."
  }
  else {
    Write-Host "Removido: $Path" -ForegroundColor DarkGray
  }
}

function Invoke-FvmFlutter([string[]]$Arguments) {
  & fvm flutter @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

Write-Host 'RiderX Hotfix 10.40.6 - Mapbox integrado na tela principal' -ForegroundColor Cyan

Stop-GradleDaemon

# Mantém apenas o package Android atual. A função é tolerante a arquivos que
# desaparecem enquanto o Windows percorre a pasta.
Remove-PathSafely (Join-Path $App 'android\app\src\main\kotlin\com\example\uber_driver_app')
Remove-PathSafely (Join-Path $App 'android\app\src\main\kotlin\io\ridex\uber_driver_app')
Remove-PathSafely (Join-Path $App 'android\app\src\main\kotlin\com\insiders\ridexdriver')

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
    Invoke-FvmFlutter -Arguments @('test')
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
