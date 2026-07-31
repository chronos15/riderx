$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

foreach ($App in @("apps/client_app", "apps/driver_app")) {
  Push-Location (Join-Path $Root $App)
  try {
    if (-not (Test-Path .env)) { Copy-Item .env.example .env }
    if (Get-Command fvm -ErrorAction SilentlyContinue) {
      & fvm flutter pub get
    } else {
      & flutter pub get
    }
    if ($LASTEXITCODE -ne 0) { throw "Falha ao gerar pubspec.lock em ${App}." }
  } finally { Pop-Location }
}

Push-Location (Join-Path $Root "apps/admin_panel")
try {
  npm install --package-lock-only --ignore-scripts --no-audit --no-fund
  if ($LASTEXITCODE -ne 0) { throw "Falha ao gerar package-lock.json." }
} finally { Pop-Location }

Write-Host "Lockfiles gerados. Versione os três arquivos antes do piloto." -ForegroundColor Green
