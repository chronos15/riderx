param(
  [switch]$ReinstallGlobalFvm
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Apps = @(
  (Join-Path $Root 'apps\driver_app'),
  (Join-Path $Root 'apps\client_app')
)

foreach ($App in $Apps) {
  if (-not (Test-Path $App)) { continue }
  foreach ($Relative in @('.dart_tool', 'build', 'android\.gradle', 'android\app\build')) {
    $Target = Join-Path $App $Relative
    if (Test-Path $Target) { Remove-Item -Recurse -Force $Target }
  }
}

if ($ReinstallGlobalFvm) {
  Write-Host 'Reinstalando o executavel global do FVM com o Dart atual...' -ForegroundColor Yellow
  try { & dart pub global deactivate fvm } catch { }
  & dart pub global activate fvm
  if ($LASTEXITCODE -ne 0) { throw 'Nao foi possivel reinstalar o FVM.' }
}

Push-Location (Join-Path $Root 'apps\driver_app')
try {
  & fvm flutter --version
  if ($LASTEXITCODE -ne 0) {
    throw 'O FVM ainda nao consegue iniciar o Flutter. Execute novamente com -ReinstallGlobalFvm.'
  }
  & fvm flutter clean
  & fvm flutter pub get
}
finally {
  Pop-Location
}

Write-Host 'Cache de kernel e artefatos do projeto reconstruidos.' -ForegroundColor Green
