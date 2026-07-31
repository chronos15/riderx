$ErrorActionPreference = "Stop"

Write-Host "== Instalacao Supabase CLI - Windows ==" -ForegroundColor Cyan

if (Get-Command supabase -ErrorAction SilentlyContinue) {
  supabase --version
  Write-Host "Supabase CLI ja esta instalado." -ForegroundColor Green
  exit 0
}

if (Get-Command scoop -ErrorAction SilentlyContinue) {
  Write-Host "Instalando Supabase CLI via Scoop..." -ForegroundColor Cyan
  scoop install supabase
  supabase --version
  exit 0
}

if (Get-Command npm -ErrorAction SilentlyContinue) {
  Write-Host "Scoop nao encontrado. Instalando Supabase CLI como dependencia dev do projeto..." -ForegroundColor Yellow
  cd ..
  npm install -D supabase
  npx supabase --version
  exit 0
}

Write-Host "Nao encontrei Scoop nem npm." -ForegroundColor Red
Write-Host "Instale Node.js ou Scoop, depois rode novamente." -ForegroundColor Yellow
exit 1
