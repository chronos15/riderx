param(
  [string]$ProjectRef = "",
  [switch]$DeployEdgeFunctions
)

$ErrorActionPreference = "Stop"

Write-Host "== Uber Project - Deploy automatico Supabase Etapa 2 v2 ==" -ForegroundColor Cyan

function Invoke-SupabaseCli {
  param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Args)

  if (Get-Command supabase -ErrorAction SilentlyContinue) {
    & supabase @Args
    return
  }

  if (Get-Command npx -ErrorAction SilentlyContinue) {
    Write-Host "Supabase CLI global nao encontrado. Usando npx supabase..." -ForegroundColor Yellow
    & npx supabase @Args
    return
  }

  Write-Host "Supabase CLI nao encontrado e npx tambem nao esta disponivel." -ForegroundColor Red
  Write-Host "Instale o Supabase CLI pelo Scoop: scoop install supabase" -ForegroundColor Yellow
  Write-Host "Ou instale como dependencia do projeto: npm install -D supabase" -ForegroundColor Yellow
  exit 1
}

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  $candidateEnvFiles = @(
    ".\apps\client_app\.env",
    ".\apps\driver_app\.env",
    ".\apps\admin_panel\.env",
    ".\.env"
  )

  foreach ($envFile in $candidateEnvFiles) {
    if (Test-Path $envFile) {
      $content = Get-Content $envFile -Raw
      if ($content -match "SUPABASE_URL\s*=\s*https://([a-zA-Z0-9-]+)\.supabase\.co") {
        $ProjectRef = $Matches[1]
        break
      }
      if ($content -match "VITE_SUPABASE_URL\s*=\s*https://([a-zA-Z0-9-]+)\.supabase\.co") {
        $ProjectRef = $Matches[1]
        break
      }
    }
  }
}

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
  $ProjectRef = Read-Host "Informe o Project Ref do Supabase"
}

Write-Host "Project Ref: $ProjectRef" -ForegroundColor Green

Write-Host "Fazendo login/link no Supabase..." -ForegroundColor Cyan
Invoke-SupabaseCli login
Invoke-SupabaseCli link --project-ref $ProjectRef

Write-Host "Aplicando migrations no banco remoto..." -ForegroundColor Cyan
Invoke-SupabaseCli db push

if ($DeployEdgeFunctions) {
  Write-Host "Deploy das Edge Functions..." -ForegroundColor Cyan
  $functions = @(
    "request_ride",
    "accept_ride",
    "update_driver_location",
    "start_ride",
    "finish_ride",
    "cancel_ride",
    "approve_driver",
    "route_directions",
    "places_autocomplete",
    "create_payment_checkout",
    "confirm_cash_payment",
    "refund_payment"
  )

  foreach ($fn in $functions) {
    if (Test-Path ".\supabase\functions\$fn\index.ts") {
      Write-Host "Deploy: $fn" -ForegroundColor Yellow
      Invoke-SupabaseCli functions deploy $fn --project-ref $ProjectRef
    } else {
      Write-Host "Pulando ${fn}: arquivo nao encontrado." -ForegroundColor DarkYellow
    }
  }

  if (Test-Path ".\supabase\functions\payment_webhook\index.ts") {
    Write-Host "Deploy: payment_webhook (endpoint publico com assinatura validada)" -ForegroundColor Yellow
    Invoke-SupabaseCli functions deploy payment_webhook --project-ref $ProjectRef --no-verify-jwt
  }
} else {
  Write-Host "Edge Functions nao foram publicadas. A Etapa 10 exige a publicacao para pagamentos reais." -ForegroundColor Yellow
  Write-Host "Para publicar as Edge Functions:"
  Write-Host "powershell -ExecutionPolicy Bypass -File .\scripts\deploy_backend_windows.ps1 -DeployEdgeFunctions"
}

Write-Host "" 
Write-Host "Deploy concluido." -ForegroundColor Green
Write-Host "Se ainda aparecer 404 de RPC, aguarde alguns segundos e rode no SQL Editor: notify pgrst, 'reload schema';"
