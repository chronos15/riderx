param([ValidateSet('appbundle','apk','both')][string]$AndroidArtifact='both')
$ErrorActionPreference='Stop'
$Root=Split-Path -Parent $PSScriptRoot; Set-Location $Root
. (Join-Path $PSScriptRoot 'release_toolchain_10_42.ps1')
Initialize-RiderXJava -RequiredMajor 21 | Out-Null
function Invoke-Flutter([string[]]$Arguments) {
  if (Get-Command fvm -ErrorAction SilentlyContinue) { & fvm flutter @Arguments }
  elseif (Get-Command flutter -ErrorAction SilentlyContinue) { & flutter @Arguments }
  else { throw 'Flutter/FVM não encontrado.' }
  if ($LASTEXITCODE -ne 0) { throw "Flutter falhou: $($Arguments -join ' ')" }
}
Invoke-RiderXPython @('.\scripts\prepare_release_env_10_42.py','--mode','release')
Invoke-RiderXPython @('.\scripts\check_toolchain_10_42.py','--strict')
Invoke-RiderXPython @('.\scripts\verify_release_candidate_10_42.py','--strict-lockfiles','--enforce-functional-baseline')
foreach ($App in @('client_app','driver_app')) {
  $Path=Join-Path 'apps' $App
  if (-not (Test-Path (Join-Path $Path 'android/key.properties'))) { throw "$App sem android/key.properties de produção." }
  Push-Location $Path
  try {
    Invoke-Flutter @('pub','get','--enforce-lockfile')
    Invoke-Flutter @('analyze'); Invoke-Flutter @('test')
    if ($AndroidArtifact -in @('appbundle','both')) { Invoke-Flutter @('build','appbundle','--release') }
    if ($AndroidArtifact -in @('apk','both')) { Invoke-Flutter @('build','apk','--release') }
  } finally { Pop-Location }
}
Push-Location .\apps\admin_panel
try { npm ci; if ($LASTEXITCODE -ne 0) { throw 'npm ci falhou.' }; npm run build; if ($LASTEXITCODE -ne 0) { throw 'build Admin falhou.' } } finally { Pop-Location }
$Out=Join-Path $Root 'release-output/10.42-RC1.1'; New-Item -ItemType Directory -Force -Path $Out | Out-Null
Get-ChildItem apps/*/build/app/outputs -Recurse -File -ErrorAction SilentlyContinue | Copy-Item -Destination $Out -Force
Copy-Item apps/admin_panel/dist (Join-Path $Out 'admin-panel') -Recurse -Force
Get-ChildItem $Out -Recurse -File | Get-FileHash -Algorithm SHA256 | ForEach-Object { "$($_.Hash.ToLower())  $($_.Path.Substring($Out.Length+1).Replace('\\','/'))" } | Set-Content (Join-Path $Out 'SHA256SUMS.txt') -Encoding utf8
Write-Host "Release Candidate criado em $Out" -ForegroundColor Green
