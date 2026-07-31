param(
  [ValidateSet('contracts', 'local', 'remote', 'all')]
  [string]$Mode = 'contracts',
  [switch]$SkipFlutter,
  [switch]$SkipAdmin,
  [switch]$KeepSupabaseRunning
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$ArtifactDir = Join-Path $Root 'artifacts\regression'
New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
$StartedAt = Get-Date

function Invoke-Checked {
  param([string]$Label, [scriptblock]$Command)
  Write-Host "`n== $Label ==" -ForegroundColor Cyan
  & $Command
  if ($LASTEXITCODE -ne 0) {
    throw "$Label falhou com exit code $LASTEXITCODE."
  }
}

function Invoke-NodeTests {
  param([string]$Folder, [string]$LogName)
  $files = Get-ChildItem -Path $Folder -Filter '*.test.mjs' -File | Sort-Object FullName
  if ($files.Count -eq 0) { throw "Nenhum teste encontrado em $Folder." }
  $paths = @($files | ForEach-Object { $_.FullName })
  & node --test --test-reporter=spec @paths 2>&1 | Tee-Object -FilePath (Join-Path $ArtifactDir $LogName)
  if ($LASTEXITCODE -ne 0) { throw "Testes Node falharam em $Folder." }
}

function Import-SupabaseStatusEnv {
  $statusLines = & supabase status -o env 2>&1
  if ($LASTEXITCODE -ne 0) { throw "Falha ao obter supabase status -o env.`n$($statusLines -join "`n")" }
  $values = @{}
  foreach ($line in $statusLines) {
    if ($line -match '^\s*([A-Z0-9_]+)=(.*)$') {
      $key = $Matches[1]
      $value = $Matches[2].Trim().Trim('"').Trim("'")
      $values[$key] = $value
    }
  }
  $url = $values['API_URL']
  if (-not $url) { $url = $values['SUPABASE_URL'] }
  $anon = $values['ANON_KEY']
  if (-not $anon) { $anon = $values['PUBLISHABLE_KEY'] }
  $service = $values['SERVICE_ROLE_KEY']
  if (-not $service) { $service = $values['SECRET_KEY'] }
  if (-not $url -or -not $anon -or -not $service) {
    throw 'Não foi possível extrair API_URL, ANON_KEY e SERVICE_ROLE_KEY do Supabase local.'
  }
  $env:SUPABASE_URL = $url
  $env:SUPABASE_ANON_KEY = $anon
  $env:SUPABASE_SERVICE_ROLE_KEY = $service
}

try {
  Invoke-Checked 'Validação estrutural da Etapa 10.43' {
    python .\scripts\verify_stage_10_43.py --enforce-functional-baseline
  }

  Invoke-Checked 'Contratos Node' {
    Invoke-NodeTests -Folder (Join-Path $Root 'tests\regression\contracts') -LogName 'contracts.log'
  }

  if (-not $SkipFlutter) {
    Invoke-Checked 'Flutter tests Cliente' {
      Push-Location .\apps\client_app
      try {
        if (Test-Path .\pubspec.lock) { flutter pub get --enforce-lockfile } else { flutter pub get }
        if ($LASTEXITCODE -ne 0) { throw 'Falha ao restaurar dependências do Cliente.' }
        flutter test --no-pub
      } finally { Pop-Location }
    }
    Invoke-Checked 'Flutter tests Motorista' {
      Push-Location .\apps\driver_app
      try {
        if (Test-Path .\pubspec.lock) { flutter pub get --enforce-lockfile } else { flutter pub get }
        if ($LASTEXITCODE -ne 0) { throw 'Falha ao restaurar dependências do Motorista.' }
        flutter test --no-pub
      } finally { Pop-Location }
    }
  }

  if (-not $SkipAdmin) {
    Invoke-Checked 'Admin typecheck' {
      Push-Location .\apps\admin_panel
      try {
        if (Test-Path .\package-lock.json) { npm ci } else { npm install }
        npm run typecheck
      } finally { Pop-Location }
    }
  }

  if ($Mode -in @('local', 'all')) {
    if (-not (Get-Command supabase -ErrorAction SilentlyContinue)) {
      throw 'Supabase CLI não encontrado. Instale antes de executar -Mode local.'
    }
    Invoke-Checked 'Supabase local start' { supabase start }
    Invoke-Checked 'Supabase local reset' { supabase db reset }
    Import-SupabaseStatusEnv
    $env:RIDERX_RUN_E2E = 'true'
    Remove-Item Env:RIDERX_E2E_ALLOW_REMOTE -ErrorAction SilentlyContinue
    Remove-Item Env:RIDERX_E2E_CONFIRM_DESTRUCTIVE -ErrorAction SilentlyContinue
    Invoke-Checked 'E2E contra Supabase local' {
      Invoke-NodeTests -Folder (Join-Path $Root 'tests\regression\e2e') -LogName 'e2e-local.log'
    }
  }

  if ($Mode -eq 'remote') {
    $env:RIDERX_RUN_E2E = 'true'
    Invoke-Checked 'E2E contra projeto remoto de testes' {
      Invoke-NodeTests -Folder (Join-Path $Root 'tests\regression\e2e') -LogName 'e2e-remote.log'
    }
  }

  $result = [ordered]@{
    stage = '10.43'
    mode = $Mode
    status = 'passed'
    startedAt = $StartedAt.ToString('o')
    finishedAt = (Get-Date).ToString('o')
    target = if ($env:SUPABASE_URL) { ([uri]$env:SUPABASE_URL).GetLeftPart([System.UriPartial]::Authority) } else { $null }
  }
  $result | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $ArtifactDir 'LAST_RUN.json')
  Write-Host "`nEtapa 10.43 concluída sem falhas." -ForegroundColor Green
}
catch {
  $result = [ordered]@{
    stage = '10.43'
    mode = $Mode
    status = 'failed'
    startedAt = $StartedAt.ToString('o')
    finishedAt = (Get-Date).ToString('o')
    error = $_.Exception.Message
  }
  $result | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $ArtifactDir 'LAST_RUN.json')
  throw
}
finally {
  if (($Mode -in @('local', 'all')) -and -not $KeepSupabaseRunning) {
    if (Get-Command supabase -ErrorAction SilentlyContinue) {
      supabase stop --no-backup 2>$null | Out-Null
    }
  }
}
