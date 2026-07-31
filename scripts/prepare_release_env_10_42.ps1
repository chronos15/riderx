param(
  [ValidateSet("ci", "development", "release")]
  [string]$Mode = "development"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Push-Location $Root
try {
  $Python = if (Get-Command python -ErrorAction SilentlyContinue) { "python" } elseif (Get-Command py -ErrorAction SilentlyContinue) { "py" } else { throw "Python 3 não encontrado." }
  & $Python .\scripts\prepare_release_env_10_42.py --mode $Mode
  if ($LASTEXITCODE -ne 0) { throw "Pré-validação dos ambientes falhou." }
} finally {
  Pop-Location
}
