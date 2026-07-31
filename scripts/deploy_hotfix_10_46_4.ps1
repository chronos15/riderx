param(
  [ValidateSet('all','secrets','db-push','functions','verify')]
  [string]$Action = 'all',

  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[a-z0-9]{20}$')]
  [string]$ProjectRef,

  [ValidateSet('sandbox','production')]
  [string]$AsaasEnvironment = 'sandbox',

  [string]$AsaasApiKey = '',
  [string]$AsaasWebhookToken = '',
  [switch]$SkipLink
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$hotfix = Join-Path $root 'executar_hotfix_10_46_4.ps1'
if (-not (Test-Path -LiteralPath $hotfix)) {
  throw "Script do Hotfix 10.46.4 não encontrado: $hotfix"
}

$arguments = @{
  Action = $Action
  ProjectRef = $ProjectRef
  AsaasEnvironment = $AsaasEnvironment
  AsaasApiKey = $AsaasApiKey
  AsaasWebhookToken = $AsaasWebhookToken
}
if ($SkipLink) { $arguments.SkipLink = $true }

& $hotfix @arguments
