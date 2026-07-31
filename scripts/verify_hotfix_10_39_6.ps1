param(
  [string]$Root = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = "Stop"

$checks = @(
  @{
    Path = "apps\driver_app\lib\views\home\driver_home_page.dart"
    Marker = "Future<void> _openExpandedMap"
  },
  @{
    Path = "apps\driver_app\lib\views\home\driver_home_page.dart"
    Marker = "await navigation.startFreeDrive"
  },
  @{
    Path = "apps\driver_app\android\app\src\main\kotlin\com\insiders\riderxdriver\RiderXNavigationActivity.kt"
    Marker = "private fun applyNavigationChromeTheme"
  },
  @{
    Path = "apps\driver_app\android\app\src\main\res\values\colors.xml"
    Marker = "riderx_nav_status_surface"
  },
  @{
    Path = "apps\driver_app\android\app\src\main\res\values\styles.xml"
    Marker = "android:forceDarkAllowed"
  }
)

foreach ($check in $checks) {
  $fullPath = Join-Path $Root $check.Path
  if (-not (Test-Path $fullPath)) {
    throw "Arquivo não encontrado: $($check.Path)"
  }
  $content = Get-Content -Raw -Path $fullPath
  if (-not $content.Contains($check.Marker)) {
    throw "Marcador ausente em $($check.Path): $($check.Marker)"
  }
  Write-Host "OK  $($check.Path)" -ForegroundColor Green
}

Write-Host "Hotfix 10.39.6 aplicado corretamente." -ForegroundColor Cyan
