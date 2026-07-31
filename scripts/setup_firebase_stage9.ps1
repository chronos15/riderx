param(
  [Parameter(Mandatory = $true)][string]$FirebaseProjectId,
  [string]$Organization = "io.ridex"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

if (-not (Get-Command flutter -ErrorAction SilentlyContinue) -and -not (Get-Command fvm -ErrorAction SilentlyContinue)) {
  throw "Flutter não está disponível no PATH. Use 'fvm flutter' ou ajuste o PATH antes de continuar."
}

$useFvm = $null -ne (Get-Command fvm -ErrorAction SilentlyContinue)
function Invoke-Flutter {
  param([Parameter(Mandatory = $true)][string[]]$CommandArguments)
  if ($useFvm) { & fvm flutter @CommandArguments } else { & flutter @CommandArguments }
  if ($LASTEXITCODE -ne 0) { throw "Falha ao executar Flutter: $($CommandArguments -join ' ')" }
}
function Invoke-Dart {
  param([Parameter(Mandatory = $true)][string[]]$CommandArguments)
  if ($useFvm) { & fvm dart @CommandArguments } else { & dart @CommandArguments }
  if ($LASTEXITCODE -ne 0) { throw "Falha ao executar Dart: $($CommandArguments -join ' ')" }
}

Invoke-Dart -CommandArguments @("pub", "global", "activate", "flutterfire_cli")

$apps = @(
  @{
    Path = Join-Path $root "apps/client_app"
    AndroidPackage = "$Organization.uber_client_app"
    IosBundleId = "$Organization.uberClientApp"
  },
  @{
    Path = Join-Path $root "apps/driver_app"
    AndroidPackage = "$Organization.uber_driver_app"
    IosBundleId = "$Organization.uberDriverApp"
  }
)

foreach ($app in $apps) {
  Push-Location $app.Path
  try {
    Invoke-Flutter -CommandArguments @("create", "--platforms=android,ios", "--org", $Organization, ".")
    Invoke-Flutter -CommandArguments @("pub", "get")
    Invoke-Dart -CommandArguments @(
      "pub", "global", "run", "flutterfire_cli:flutterfire", "configure",
      "--project=$FirebaseProjectId",
      "--platforms=android,ios",
      "--android-package-name=$($app.AndroidPackage)",
      "--ios-bundle-id=$($app.IosBundleId)",
      "--out=lib/core/config/firebase_options.dart",
      "--yes"
    )

    $gradle = Join-Path $app.Path "android/app/build.gradle.kts"
    if (Test-Path $gradle) {
      $content = Get-Content $gradle -Raw
      $content = $content -replace 'namespace\s*=\s*"[^"]+"', "namespace = `"$($app.AndroidPackage)`""
      $content = $content -replace 'applicationId\s*=\s*"[^"]+"', "applicationId = `"$($app.AndroidPackage)`""
      if ($content -notmatch "isCoreLibraryDesugaringEnabled") {
        $content = $content -replace "compileOptions\s*\{", "compileOptions {`r`n        isCoreLibraryDesugaringEnabled = true"
      }
      if ($content -notmatch "multiDexEnabled") {
        $content = $content -replace "defaultConfig\s*\{", "defaultConfig {`r`n        multiDexEnabled = true"
      }
      if ($content -notmatch "coreLibraryDesugaring\(") {
        $content += "`r`n`r`ndependencies {`r`n    coreLibraryDesugaring(`"com.android.tools:desugar_jdk_libs:2.1.4`")`r`n}`r`n"
      }
      Set-Content -Path $gradle -Value $content -Encoding UTF8
    }

    if ($app.AndroidPackage -eq "$Organization.uber_driver_app") {
      $driverMainDir = Join-Path $app.Path "android/app/src/main/kotlin/io/ridex/uber_driver_app"
      New-Item -ItemType Directory -Force -Path $driverMainDir | Out-Null
      @"
package io.ridex.uber_driver_app

import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity()
"@ | Set-Content -Path (Join-Path $driverMainDir "MainActivity.kt") -Encoding UTF8
    }

    $xcodeProject = Join-Path $app.Path "ios/Runner.xcodeproj/project.pbxproj"
    if (Test-Path $xcodeProject) {
      $xcodeLines = Get-Content $xcodeProject | ForEach-Object {
        if ($_ -match 'PRODUCT_BUNDLE_IDENTIFIER\s*=') {
          $indent = $_ -replace 'PRODUCT_BUNDLE_IDENTIFIER.*$', ''
          if ($_ -match 'RunnerTests') {
            "${indent}PRODUCT_BUNDLE_IDENTIFIER = $($app.IosBundleId).RunnerTests;"
          } else {
            "${indent}PRODUCT_BUNDLE_IDENTIFIER = $($app.IosBundleId);"
          }
        } else {
          $_
        }
      }
      Set-Content -Path $xcodeProject -Value $xcodeLines -Encoding UTF8
    }

    Invoke-Flutter -CommandArguments @("pub", "get")
  }
  finally {
    Pop-Location
  }
}

Write-Host "Firebase configurado nos apps Cliente e Motorista." -ForegroundColor Green
Write-Host "No iOS, habilite Push Notifications e Background Modes > Remote notifications no Xcode." -ForegroundColor Yellow
Write-Host "Para instalar o acompanhamento visual Rider X, execute scripts/setup_live_tracking_notifications_stage9_1.ps1." -ForegroundColor Cyan
