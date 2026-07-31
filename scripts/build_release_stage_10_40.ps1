param(
  [ValidateSet("client", "driver", "both")]
  [string]$App = "both",
  [ValidateSet("apk", "appbundle")]
  [string]$Format = "apk"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Build-App([string]$RelativePath) {
  $AndroidPath = Join-Path $Root "$RelativePath/android"
  if (-not (Test-Path (Join-Path $AndroidPath "key.properties"))) {
    throw "Assinatura ausente em $RelativePath/android/key.properties. Use key.properties.example como modelo."
  }
  Push-Location (Join-Path $Root $RelativePath)
  try {
    if (-not (Test-Path .env)) { throw "Arquivo .env ausente em $RelativePath." }
    $Args = @("build", $Format, "--release")
    if (Get-Command fvm -ErrorAction SilentlyContinue) { & fvm flutter @Args } else { & flutter @Args }
    if ($LASTEXITCODE -ne 0) { throw "Build release falhou em ${RelativePath}." }
  } finally { Pop-Location }
}

if ($App -in @("client", "both")) { Build-App "apps/client_app" }
if ($App -in @("driver", "both")) { Build-App "apps/driver_app" }
