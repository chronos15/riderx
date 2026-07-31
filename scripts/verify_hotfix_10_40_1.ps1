param(
  [string]$Root = (Split-Path -Parent $PSScriptRoot),
  [switch]$RunFlutter
)

$ErrorActionPreference = 'Stop'

function Assert-FileContains {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Pattern,
    [Parameter(Mandatory = $true)][string]$Description
  )

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "Arquivo ausente: ${Path}"
  }

  $content = Get-Content -Raw -LiteralPath $Path
  if ($content -notmatch $Pattern) {
    throw "Falhou: ${Description} (${Path})"
  }

  Write-Host "[OK] ${Description}" -ForegroundColor Green
}

$driver = Join-Path $Root 'apps/driver_app'
$operation = Join-Path $driver 'lib/views/home/driver_operation_page.dart'
$layout = Join-Path $driver 'lib/widgets/incoming_offer_layout.dart'
$layoutTest = Join-Path $driver 'test/incoming_offer_layout_test.dart'
$manifest = Join-Path $driver 'android/app/src/main/AndroidManifest.xml'
$pubspec = Join-Path $driver 'pubspec.yaml'
$marker = Join-Path $Root 'HOTFIX_10_40_1_APPLIED.txt'

Assert-FileContains $marker 'Hotfix 10\.40\.1' 'Marcador do Hotfix 10.40.1'
Assert-FileContains $pubspec 'version:\s*1\.0\.17\+33' 'Versão do app Motorista incrementada'
Assert-FileContains $operation 'return const _IncomingRidePresentation\(\);' 'Tela exclusiva para chamada recebida'
Assert-FileContains $operation 'const _IncomingRideBackdrop\(\)' 'Fundo Flutter sem PlatformView Mapbox'
Assert-FileContains $operation 'useCompactIncomingOfferLayout' 'Fallback para janela compacta'
Assert-FileContains $operation '_buildCompactOfferCard' 'Card compacto utilizável'
Assert-FileContains $layout 'windowHeight < 500' 'Limite de altura compacta centralizado'
Assert-FileContains $layoutTest 'useCompactIncomingOfferLayout\(220\)' 'Teste de janela semelhante ao print'
Assert-FileContains $manifest 'android:resizeableActivity="false"' 'Modo flutuante/multiwindow bloqueado'
Assert-FileContains $manifest 'android:supportsPictureInPicture="false"' 'Picture-in-Picture desativado'

if ($RunFlutter) {
  Push-Location $driver
  try {
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter pub get
      if ($LASTEXITCODE -ne 0) { throw 'flutter pub get falhou.' }
      & fvm flutter analyze
      if ($LASTEXITCODE -ne 0) { throw 'flutter analyze falhou.' }
      & fvm flutter test
      if ($LASTEXITCODE -ne 0) { throw 'flutter test falhou.' }
    } else {
      & flutter pub get
      if ($LASTEXITCODE -ne 0) { throw 'flutter pub get falhou.' }
      & flutter analyze
      if ($LASTEXITCODE -ne 0) { throw 'flutter analyze falhou.' }
      & flutter test
      if ($LASTEXITCODE -ne 0) { throw 'flutter test falhou.' }
    }
  }
  finally {
    Pop-Location
  }
}

Write-Host ''
Write-Host 'Hotfix 10.40.1 validado estruturalmente.' -ForegroundColor Cyan
if (-not $RunFlutter) {
  Write-Host 'Use -RunFlutter para executar analyze e testes no seu ambiente.' -ForegroundColor Yellow
}
