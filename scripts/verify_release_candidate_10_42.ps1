param(
  [switch]$StrictLockfiles,
  [switch]$SkipFlutter,
  [switch]$SkipAdmin,
  [ValidateSet('ci','development','release')][string]$EnvironmentMode = 'development'
)
$ErrorActionPreference='Stop'
$Root=Split-Path -Parent $PSScriptRoot
Set-Location $Root
. (Join-Path $PSScriptRoot 'release_toolchain_10_42.ps1')
Initialize-RiderXJava -RequiredMajor 21 | Out-Null
function Invoke-Flutter([string[]]$Arguments) {
  if (Get-Command fvm -ErrorAction SilentlyContinue) { & fvm flutter @Arguments }
  elseif (Get-Command flutter -ErrorAction SilentlyContinue) { & flutter @Arguments }
  else { throw 'Flutter/FVM não encontrado.' }
  if ($LASTEXITCODE -ne 0) { throw "Flutter falhou: $($Arguments -join ' ')" }
}
Invoke-RiderXPython @('.\scripts\prepare_release_env_10_42.py','--mode',$EnvironmentMode)
$VerifyArgs = @('.\scripts\verify_release_candidate_10_42.py', '--enforce-functional-baseline')
if ($StrictLockfiles) { $VerifyArgs += '--strict-lockfiles' }
Invoke-RiderXPython $VerifyArgs
if (-not $SkipFlutter) {
  Invoke-RiderXPython @('.\scripts\check_toolchain_10_42.py','--strict')
  foreach ($App in @('apps/client_app','apps/driver_app')) {
    Push-Location $App
    try {
      if ($StrictLockfiles) { Invoke-Flutter @('pub','get','--enforce-lockfile') } else { Invoke-Flutter @('pub','get') }
      Invoke-Flutter @('analyze')
      Invoke-Flutter @('test')
    } finally { Pop-Location }
  }
}
if (-not $SkipAdmin) {
  Push-Location .\apps\admin_panel
  try {
    if ($StrictLockfiles) { npm ci } elseif (Test-Path package-lock.json) { npm ci } else { npm install }
    if ($LASTEXITCODE -ne 0) { throw 'Instalação npm falhou.' }
    npm run check
    if ($LASTEXITCODE -ne 0) { throw 'Validação do painel falhou.' }
  } finally { Pop-Location }
}
Invoke-RiderXPython $VerifyArgs
Write-Host 'Etapa 10.42 validada.' -ForegroundColor Green
