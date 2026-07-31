param(
  [string]$MapboxAccessToken = "",
  [string]$ProjectRef = "",
  [switch]$DeployFunctions
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Invoke-SupabaseCli {
  param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Args)
  if (Get-Command supabase -ErrorAction SilentlyContinue) {
    & supabase @Args
  } elseif (Get-Command npx -ErrorAction SilentlyContinue) {
    & npx supabase @Args
  } else {
    throw "Supabase CLI e npx não foram encontrados."
  }
  if ($LASTEXITCODE -ne 0) { throw "Supabase CLI falhou: $($Args -join ' ')" }
}

function Read-EnvValue([string]$Path, [string]$Name) {
  if (-not (Test-Path $Path)) { return "" }
  $Line = Get-Content $Path | Where-Object { $_ -match "^$([regex]::Escape($Name))=" } | Select-Object -First 1
  if (-not $Line) { return "" }
  return ($Line -split '=', 2)[1].Trim()
}

if ([string]::IsNullOrWhiteSpace($MapboxAccessToken)) {
  $MapboxAccessToken = Read-EnvValue ".\apps\client_app\.env" "MAPBOX_ACCESS_TOKEN"
}
if ([string]::IsNullOrWhiteSpace($MapboxAccessToken) -or -not $MapboxAccessToken.StartsWith("pk.")) {
  throw "Informe um MAPBOX_ACCESS_TOKEN público iniciado por pk."
}

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  $SupabaseUrl = Read-EnvValue ".\apps\client_app\.env" "SUPABASE_URL"
  if ($SupabaseUrl -match "https://([a-zA-Z0-9-]+)\.supabase\.co") { $ProjectRef = $Matches[1] }
}
if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  $ProjectRef = Read-Host "Informe o Project Ref do Supabase"
}

Invoke-SupabaseCli login
Invoke-SupabaseCli link --project-ref $ProjectRef
Invoke-SupabaseCli secrets set "MAPBOX_ACCESS_TOKEN=$MapboxAccessToken" --project-ref $ProjectRef

if ($DeployFunctions) {
  foreach ($FunctionName in @("route_directions", "places_autocomplete")) {
    Invoke-SupabaseCli functions deploy $FunctionName --project-ref $ProjectRef
  }
}

Write-Host "Mapbox configurado no Supabase." -ForegroundColor Green
if (-not $DeployFunctions) {
  Write-Host "Para publicar rotas e busca, execute novamente com -DeployFunctions." -ForegroundColor Yellow
}
