param(
  [ValidateSet('clean', 'validate', 'run', 'apk-debug')]
  [string]$Action = 'run'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root 'apps\driver_app'
$RequiredWidget = Join-Path $App 'lib\widgets\incoming_offer_layout.dart'
$OperationPage = Join-Path $App 'lib\views\home\driver_operation_page.dart'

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
    catch [System.IO.DirectoryNotFoundException] { return }
    catch [System.Management.Automation.ItemNotFoundException] { return }
    catch {
      if (-not (Test-Path -LiteralPath $Path)) { return }
      Start-Sleep -Milliseconds (250 * $Attempt)
    }
  }

  if (Test-Path -LiteralPath $Path) {
    try {
      $QuotedPath = '"' + $Path + '"'
      & cmd.exe /d /c "rd /s /q $QuotedPath" 2>$null | Out-Null
    }
    catch { }
  }

  if (Test-Path -LiteralPath $Path) {
    Write-Warning "Não foi possível remover totalmente $Path. O Flutter tentará reconstruir a pasta."
  }
}

function Invoke-FvmFlutter([string[]]$Arguments) {
  & fvm flutter @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

Write-Host 'RiderX Hotfix 10.40.7 - widget da chamada recebida' -ForegroundColor Cyan

if (-not (Test-Path -LiteralPath $RequiredWidget)) {
  throw "Arquivo obrigatório ausente após aplicar o patch: $RequiredWidget"
}

if (-not (Test-Path -LiteralPath $OperationPage)) {
  throw "Tela de operação do motorista não encontrada: $OperationPage"
}

$OperationSource = Get-Content -LiteralPath $OperationPage -Raw
if ($OperationSource -notmatch 'incoming_offer_layout\.dart') {
  throw 'driver_operation_page.dart não contém o import esperado de incoming_offer_layout.dart.'
}

$WidgetSource = Get-Content -LiteralPath $RequiredWidget -Raw
$RequiredFunctions = @(
  'useCompactIncomingOfferLayout',
  'incomingOfferAvailableHeight',
  'incomingOfferCardMaxHeight'
)
foreach ($FunctionName in $RequiredFunctions) {
  if ($WidgetSource -notmatch [regex]::Escape($FunctionName)) {
    throw "Função obrigatória ausente em incoming_offer_layout.dart: $FunctionName"
  }
}

Write-Host 'Widget da chamada validado.' -ForegroundColor Green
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
    Invoke-FvmFlutter -Arguments @('test', 'test/incoming_offer_layout_test.dart')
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
