param(
  [ValidateSet("validate", "run", "apk", "all", "db")]
  [string]$Action = "validate",
  [switch]$DeployDatabase
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$DriverApp = Join-Path $Root "apps\driver_app"
$Android = Join-Path $DriverApp "android"
$NativeMap = Join-Path $Android "app\src\main\kotlin\com\insiders\riderxdriver\RiderXEmbeddedFreeDriveMap.kt"
$Controller = Join-Path $DriverApp "lib\controllers\driver_controller.dart"
$NativeWidget = Join-Path $DriverApp "lib\widgets\native_free_drive_navigation_map.dart"
$Migration = Join-Path $Root "supabase\migrations\034_hotfix_10_40_29_native_navigation_telemetry.sql"
$BuildFile = Join-Path $Android "app\build.gradle.kts"

function Assert-File([string]$Path) {
  if (-not (Test-Path $Path)) {
    throw "Arquivo obrigatório ausente: $Path"
  }
}

function Assert-Contains([string]$Path, [string]$Pattern, [string]$Label) {
  $Text = Get-Content -Raw -Path $Path
  if ($Text -notmatch $Pattern) {
    throw "Validação falhou em ${Label}: padrão não encontrado."
  }
}

function Assert-Command([string]$Name) {
  if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
    throw "Comando não encontrado: $Name"
  }
}

function Test-Structure {
  Write-Host "RiderX Hotfix 10.40.29 - validação estrutural" -ForegroundColor Cyan
  @($NativeMap, $Controller, $NativeWidget, $Migration, $BuildFile) | ForEach-Object { Assert-File $_ }

  Assert-Contains $BuildFile 'ndkVersion\s*=\s*"28\.2\.13676358"' "NDK"
  Assert-Contains $NativeWidget "case\s+'nativeNavigationTelemetry'" "handler Flutter"
  Assert-Contains $Controller '_nativeGuidanceActive\s*&&\s*!_nativeTelemetryFallbackActive' "guarda Geolocator"
  Assert-Contains $Controller "source:\s*'mapbox_enhanced'" "fonte Mapbox"
  Assert-Contains $Migration "p_source\s+text" "RPC com source"

  $NativeText = Get-Content -Raw -Path $NativeMap
  if ($NativeText -match 'BuildConfig') {
    throw "BuildConfig não deve ser usado no renderer nativo."
  }
  if ($NativeText -match 'deleteAll\s*\(') {
    throw "deleteAll() ainda existe no renderer nativo de Active Guidance."
  }
  $ClickListeners = [regex]::Matches($NativeText, 'addClickListener\s*\(').Count
  if ($ClickListeners -ne 1) {
    throw "Quantidade inesperada de listeners de rota: $ClickListeners (esperado: 1)."
  }

  $LocalProperties = Join-Path $Android "local.properties"
  if (Test-Path $LocalProperties) {
    $SdkLine = Get-Content $LocalProperties | Where-Object { $_ -match '^sdk\.dir=' } | Select-Object -First 1
    if ($SdkLine) {
      $SdkDir = ($SdkLine -replace '^sdk\.dir=', '') -replace '\\\\', '\'
      $NdkDir = Join-Path $SdkDir "ndk\28.2.13676358"
      if (-not (Test-Path $NdkDir)) {
        Write-Warning "NDK 28.2.13676358 não encontrado em $NdkDir. Instale em Android Studio > SDK Manager > SDK Tools."
      }
    }
  }

  Write-Host "Validação estrutural aprovada." -ForegroundColor Green
}

function Invoke-FlutterValidation {
  Assert-Command "flutter"
  Push-Location $DriverApp
  try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get falhou." }
    flutter analyze
    if ($LASTEXITCODE -ne 0) { throw "flutter analyze falhou." }
  } finally {
    Pop-Location
  }
}

function Invoke-KotlinBuild {
  Push-Location $Android
  try {
    & .\gradlew.bat :app:compileDebugKotlin
    if ($LASTEXITCODE -ne 0) { throw "compileDebugKotlin falhou." }
  } finally {
    Pop-Location
  }
}

function Invoke-ApkBuild {
  Assert-Command "flutter"
  Push-Location $DriverApp
  try {
    flutter build apk --debug
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk --debug falhou." }
  } finally {
    Pop-Location
  }
}

function Invoke-DatabasePush {
  Assert-Command "npx"
  Push-Location $Root
  try {
    npx supabase db push
    if ($LASTEXITCODE -ne 0) { throw "Supabase db push falhou." }
  } finally {
    Pop-Location
  }
}

Test-Structure

switch ($Action) {
  "validate" {
    Invoke-FlutterValidation
    Invoke-KotlinBuild
  }
  "run" {
    Invoke-FlutterValidation
    Invoke-KotlinBuild
    Push-Location $DriverApp
    try { flutter run } finally { Pop-Location }
  }
  "apk" {
    Invoke-FlutterValidation
    Invoke-KotlinBuild
    Invoke-ApkBuild
  }
  "all" {
    Invoke-FlutterValidation
    Invoke-KotlinBuild
    Invoke-ApkBuild
  }
  "db" {
    Invoke-DatabasePush
  }
}

if ($DeployDatabase -and $Action -ne "db") {
  Invoke-DatabasePush
}

Write-Host "Hotfix 10.40.29 validado para a ação '$Action'." -ForegroundColor Green
