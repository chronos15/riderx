param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[a-z0-9]{20}$')]
  [string]$ProjectRef,
  [switch]$SkipLink
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
Set-Location -LiteralPath $Root

function Resolve-NpxCommand {
  $command = Get-Command 'npx.cmd' -ErrorAction SilentlyContinue
  if ($null -eq $command) { $command = Get-Command 'npx' -ErrorAction SilentlyContinue }
  if ($null -eq $command) { throw 'npx não encontrado. Instale o Node.js e abra uma nova janela do PowerShell.' }
  return $command.Source
}

function Invoke-SupabaseCli {
  param([Parameter(Mandatory = $true)][string[]]$CommandArgs, [string]$Description)
  Write-Host "[RUN] $Description" -ForegroundColor Cyan
  & $script:NpxCommand @CommandArgs
  if ($LASTEXITCODE -ne 0) { throw "Falha em '$Description' (exit code $LASTEXITCODE)." }
}

$requiredFunctions = @('create_payment_checkout', 'asaas_gateway_admin')
foreach ($functionName in $requiredFunctions) {
  $functionPath = Join-Path $Root "supabase\functions\$functionName\index.ts"
  if (-not (Test-Path -LiteralPath $functionPath)) {
    throw "Função $functionName não encontrada em '$functionPath'."
  }
}

$script:NpxCommand = Resolve-NpxCommand
Invoke-SupabaseCli -Description 'Verificar Supabase CLI' -CommandArgs @('--yes', 'supabase@latest', '--version')
if (-not $SkipLink) {
  Invoke-SupabaseCli -Description 'Vincular projeto Supabase' -CommandArgs @('--yes', 'supabase@latest', 'link', '--project-ref', $ProjectRef)
}
foreach ($functionName in $requiredFunctions) {
  Invoke-SupabaseCli -Description "Publicar $functionName 10.46.2" -CommandArgs @(
    '--yes', 'supabase@latest', 'functions', 'deploy', $functionName, '--project-ref', $ProjectRef
  )
}
Write-Host '[OK] Hotfix 10.46.2 publicado no Supabase.' -ForegroundColor Green
Write-Host 'Agora publique o painel Admin e gere uma nova build do app Cliente.' -ForegroundColor Yellow
