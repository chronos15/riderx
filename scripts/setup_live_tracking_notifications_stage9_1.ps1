param()

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$client = Join-Path $root "apps/client_app"
$android = Join-Path $client "android/app/src/main"
$templates = Join-Path $PSScriptRoot "templates/rider_x_android"

if (-not (Test-Path (Join-Path $client "android"))) {
  throw "A plataforma Android ainda não existe. Execute primeiro scripts/setup_firebase_stage9.ps1."
}

$kotlinDir = Join-Path $android "kotlin/io/ridex/uber_client_app"
$layoutDir = Join-Path $android "res/layout"
$drawableDir = Join-Path $android "res/drawable"
$valuesDir = Join-Path $android "res/values"
$valuesNightDir = Join-Path $android "res/values-night"

@($kotlinDir, $layoutDir, $drawableDir, $valuesDir, $valuesNightDir) | ForEach-Object {
  New-Item -ItemType Directory -Force -Path $_ | Out-Null
}

Copy-Item (Join-Path $templates "MainActivity.kt") (Join-Path $kotlinDir "MainActivity.kt") -Force
Copy-Item (Join-Path $templates "RiderXLiveActivityManager.kt") (Join-Path $kotlinDir "RiderXLiveActivityManager.kt") -Force
Copy-Item (Join-Path $templates "rider_x_live_activity_compact.xml") (Join-Path $layoutDir "rider_x_live_activity_compact.xml") -Force
Copy-Item (Join-Path $templates "rider_x_live_activity_expanded.xml") (Join-Path $layoutDir "rider_x_live_activity_expanded.xml") -Force
Copy-Item (Join-Path $templates "rider_x_driver_placeholder.xml") (Join-Path $drawableDir "rider_x_driver_placeholder.xml") -Force
Copy-Item (Join-Path $templates "rider_x_car.png") (Join-Path $drawableDir "rider_x_car.png") -Force
Copy-Item (Join-Path $templates "colors.xml") (Join-Path $valuesDir "rider_x_notification_colors.xml") -Force
Copy-Item (Join-Path $templates "colors-night.xml") (Join-Path $valuesNightDir "rider_x_notification_colors.xml") -Force

$gradle = Join-Path $client "android/app/build.gradle.kts"
if (Test-Path $gradle) {
  $content = Get-Content $gradle -Raw
  $content = $content -replace 'namespace\s*=\s*"[^"]+"', 'namespace = "io.ridex.uber_client_app"'
  $content = $content -replace 'applicationId\s*=\s*"[^"]+"', 'applicationId = "io.ridex.uber_client_app"'
  Set-Content -Path $gradle -Value $content -Encoding UTF8
}

$manifest = Join-Path $android "AndroidManifest.xml"
if (Test-Path $manifest) {
  $manifestContent = Get-Content $manifest -Raw
  $manifestContent = $manifestContent -replace 'android:label="[^"]*"', 'android:label="Rider X"'
  Set-Content -Path $manifest -Value $manifestContent -Encoding UTF8
}

$plist = Join-Path $client "ios/Runner/Info.plist"
if (Test-Path $plist) {
  $plistContent = Get-Content $plist -Raw
  $plistContent = $plistContent -replace '(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)', '${1}Rider X${2}'
  $plistContent = $plistContent -replace '(<key>CFBundleName</key>\s*<string>)[^<]*(</string>)', '${1}Rider X${2}'
  if ($plistContent -notmatch 'NSSupportsLiveActivities') {
    $liveActivityKeys = @"
	<key>NSSupportsLiveActivities</key>
	<true/>
	<key>NSSupportsFrequentLiveActivityUpdates</key>
	<true/>
"@
    $plistContent = $plistContent -replace '</dict>\s*</plist>', "$liveActivityKeys`r`n</dict>`r`n</plist>"
  }
  if ($plistContent -notmatch '<string>riderx</string>') {
    $urlKeys = @"
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleURLName</key>
			<string>io.ridex.uberClientApp</string>
			<key>CFBundleURLSchemes</key>
			<array><string>riderx</string></array>
		</dict>
	</array>
"@
    $plistContent = $plistContent -replace '</dict>\s*</plist>', "$urlKeys`r`n</dict>`r`n</plist>"
  }
  Set-Content -Path $plist -Value $plistContent -Encoding UTF8
}

$xcodeProject = Join-Path $client "ios/Runner.xcodeproj/project.pbxproj"
if (Test-Path $xcodeProject) {
  $xcodeLines = Get-Content $xcodeProject | ForEach-Object {
    if ($_ -match 'PRODUCT_BUNDLE_IDENTIFIER\s*=' -and $_ -notmatch 'RiderXLiveActivity') {
      $indent = $_ -replace 'PRODUCT_BUNDLE_IDENTIFIER.*$', ''
      if ($_ -match 'RunnerTests') {
        "${indent}PRODUCT_BUNDLE_IDENTIFIER = io.ridex.uberClientApp.RunnerTests;"
      } else {
        "${indent}PRODUCT_BUNDLE_IDENTIFIER = io.ridex.uberClientApp;"
      }
    } else {
      $_
    }
  }
  Set-Content -Path $xcodeProject -Value $xcodeLines -Encoding UTF8
}

$useFvm = $null -ne (Get-Command fvm -ErrorAction SilentlyContinue)
Push-Location $client
try {
  if ($useFvm) { & fvm flutter pub get } else { & flutter pub get }
  if ($LASTEXITCODE -ne 0) { throw "Falha no flutter pub get do app Cliente." }
}
finally {
  Pop-Location
}

Write-Host "Notificação de acompanhamento Rider X instalada no Android." -ForegroundColor Green
Write-Host "No iOS, conclua uma vez o alvo Widget Extension conforme README_ETAPA_9_1_NOTIFICACAO_ACOMPANHAMENTO.md." -ForegroundColor Yellow
