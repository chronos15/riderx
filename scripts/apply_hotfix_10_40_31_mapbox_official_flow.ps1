param(
  [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
  [string]$PatchFile = (Join-Path (Split-Path -Parent $PSScriptRoot) "patches\RiderX_Hotfix_10_40_31_Mapbox_Official_Flow_No_Trail.patch"),
  [switch]$CheckOnly
)

$ErrorActionPreference = "Stop"
$ProjectRoot = (Resolve-Path $ProjectRoot).Path
if (-not (Test-Path $PatchFile -PathType Leaf)) {
  throw "Patch não encontrado: ${PatchFile}"
}
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  throw "Git não encontrado no PATH. Instale o Git for Windows para aplicar o patch de forma segura."
}

Push-Location $ProjectRoot
try {
  Write-Host "RiderX Hotfix 10.40.31 - Mapbox Official Flow sem rastro"
  git apply --check --whitespace=error-all $PatchFile
  if ($LASTEXITCODE -ne 0) {
    throw "O patch não é compatível com esta base ou já foi aplicado."
  }

  if ($CheckOnly) {
    Write-Host "Patch compatível. Nenhum arquivo foi alterado."
    exit 0
  }

  git apply --whitespace=fix $PatchFile
  if ($LASTEXITCODE -ne 0) {
    throw "Falha ao aplicar o patch."
  }

  $Verifier = Join-Path $ProjectRoot "scripts\verify_hotfix_10_40_31.py"
  if ((Test-Path $Verifier) -and (Get-Command python -ErrorAction SilentlyContinue)) {
    python $Verifier
    if ($LASTEXITCODE -ne 0) {
      throw "A validação estrutural falhou após aplicar o patch."
    }
  }

  Write-Host "Hotfix 10.40.31 aplicado com sucesso."
} finally {
  Pop-Location
}
