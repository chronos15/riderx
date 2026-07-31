param([switch]$SkipToolchainCheck)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
. (Join-Path $PSScriptRoot 'release_toolchain_10_42.ps1')

$ExpectedWrapperHash = '81a82aaea5abcc8ff68b3dfcb58b3c3c429378efd98e7433460610fecd7ae45f'
$ExpectedDistributionHash = '20f1b1176237254a6fc204d8434196fa11a4cfb387567519c61556e8710aed78'
$GenerationReport = Join-Path $Root 'artifacts\release_candidate\LOCKFILE_GENERATION_LAST_RUN.json'

function Get-Sha256([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Test-WrapperState([string]$AndroidPath) {
  $jar = Join-Path $AndroidPath 'gradle\wrapper\gradle-wrapper.jar'
  $properties = Join-Path $AndroidPath 'gradle\wrapper\gradle-wrapper.properties'
  if (-not (Test-Path $jar) -or -not (Test-Path $properties)) { return $false }
  $hashOk = (Get-Sha256 $jar) -eq $ExpectedWrapperHash
  $text = Get-Content -LiteralPath $properties -Raw
  $urlOk = $text -match 'gradle-8\.13-bin\.zip'
  $distributionOk = $text -match "distributionSha256Sum=$ExpectedDistributionHash"
  return ($hashOk -and $urlOk -and $distributionOk)
}

function Restore-DirectorySnapshot([string]$Snapshot, [string]$Destination) {
  foreach ($relative in @('gradlew','gradlew.bat','gradle\wrapper\gradle-wrapper.jar','gradle\wrapper\gradle-wrapper.properties')) {
    $source = Join-Path $Snapshot $relative
    $target = Join-Path $Destination $relative
    if (Test-Path -LiteralPath $source -PathType Leaf) {
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
      Copy-Item -LiteralPath $source -Destination $target -Force
    } elseif (Test-Path -LiteralPath $target -PathType Leaf) {
      Remove-Item -LiteralPath $target -Force
    }
  }
}

function Update-GradleWrapper([string]$AppPath) {
  $android = Join-Path $Root "$AppPath\android"
  $batch = Join-Path $android 'gradlew.bat'
  if (-not (Test-Path -LiteralPath $batch -PathType Leaf)) { throw "$AppPath sem android\gradlew.bat." }

  Normalize-RiderXBatchFile -Path $batch
  if (Test-WrapperState -AndroidPath $android) {
    Write-Host "[OK] $AppPath já possui o Wrapper oficial Gradle 8.13." -ForegroundColor Green
    return
  }

  $snapshot = Join-Path ([System.IO.Path]::GetTempPath()) ("riderx-wrapper-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $snapshot | Out-Null
  foreach ($relative in @('gradlew','gradlew.bat','gradle\wrapper\gradle-wrapper.jar','gradle\wrapper\gradle-wrapper.properties')) {
    $source = Join-Path $android $relative
    if (Test-Path -LiteralPath $source -PathType Leaf) {
      $target = Join-Path $snapshot $relative
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
      Copy-Item -LiteralPath $source -Destination $target -Force
    }
  }

  $wrapperArgs = @(
    '--no-daemon',
    '--warning-mode=summary',
    'wrapper',
    '--gradle-version','8.13',
    '--distribution-type','bin',
    '--gradle-distribution-sha256-sum',$ExpectedDistributionHash
  )

  try {
    Push-Location $android
    try {
      Write-Host "[INFO] Atualizando Wrapper Gradle de $AppPath..." -ForegroundColor Cyan
      & .\gradlew.bat @wrapperArgs
      if ($LASTEXITCODE -ne 0) { throw "A primeira atualização do Wrapper falhou em $AppPath (exit code $LASTEXITCODE)." }
    } finally {
      Pop-Location
    }

    Normalize-RiderXBatchFile -Path $batch

    # Na maioria dos projetos a primeira execução já atualiza JAR, scripts e properties.
    # A segunda execução somente é usada quando a validação mostra que algum artefato permaneceu legado.
    if (-not (Test-WrapperState -AndroidPath $android)) {
      Push-Location $android
      try {
        Write-Host "[INFO] Wrapper ainda incompleto; executando a segunda atualização de $AppPath..." -ForegroundColor Cyan
        & .\gradlew.bat @wrapperArgs
        if ($LASTEXITCODE -ne 0) { throw "A segunda atualização do Wrapper falhou em $AppPath (exit code $LASTEXITCODE)." }
      } finally {
        Pop-Location
      }
      Normalize-RiderXBatchFile -Path $batch
    }

    if (-not (Test-WrapperState -AndroidPath $android)) {
      $actual = Get-Sha256 (Join-Path $android 'gradle\wrapper\gradle-wrapper.jar')
      throw "Wrapper inválido após atualização em $AppPath. SHA atual: $actual"
    }

    Write-Host "[OK] Wrapper oficial Gradle 8.13 aplicado em $AppPath." -ForegroundColor Green
  } catch {
    Restore-DirectorySnapshot -Snapshot $snapshot -Destination $android
    throw
  } finally {
    Remove-Item -LiteralPath $snapshot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Backup-LockfileState([string]$BackupRoot, [string[]]$Paths) {
  $state = @{}
  foreach ($relative in $Paths) {
    $source = Join-Path $Root $relative
    $exists = Test-Path -LiteralPath $source -PathType Leaf
    $state[$relative] = $exists
    if ($exists) {
      $target = Join-Path $BackupRoot $relative
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
      Copy-Item -LiteralPath $source -Destination $target -Force
    }
  }
  return $state
}

function Restore-LockfileState([string]$BackupRoot, [hashtable]$State, [string[]]$Paths) {
  foreach ($relative in $Paths) {
    $target = Join-Path $Root $relative
    if ($State[$relative]) {
      $source = Join-Path $BackupRoot $relative
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
      Copy-Item -LiteralPath $source -Destination $target -Force
    } elseif (Test-Path -LiteralPath $target -PathType Leaf) {
      Remove-Item -LiteralPath $target -Force
    }
  }
}

$startedAt = [DateTimeOffset]::UtcNow
$javaHome = ''
$status = 'failed'
$errorMessage = ''
$lockBackup = $null
$lockState = $null
$lockPaths = @(
  'apps\client_app\pubspec.lock',
  'apps\driver_app\pubspec.lock',
  'apps\admin_panel\package-lock.json',
  'artifacts\release_candidate\LOCKFILES_MANIFEST.json'
)

try {
  $javaHome = Initialize-RiderXJava -RequiredMajor 21

  Update-GradleWrapper 'apps/client_app'
  Update-GradleWrapper 'apps/driver_app'

  if (-not $SkipToolchainCheck) {
    Invoke-RiderXPython @('.\scripts\check_toolchain_10_42.py','--strict')
  }
  Invoke-RiderXPython @('.\scripts\prepare_release_env_10_42.py','--mode','development')

  $lockBackup = Join-Path ([System.IO.Path]::GetTempPath()) ("riderx-lockfiles-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $lockBackup | Out-Null
  $lockState = Backup-LockfileState -BackupRoot $lockBackup -Paths $lockPaths

  try {
    Push-Location (Join-Path $Root 'apps\client_app')
    try { Invoke-RiderXFlutter @('pub','get') } finally { Pop-Location }

    Push-Location (Join-Path $Root 'apps\driver_app')
    try { Invoke-RiderXFlutter @('pub','get') } finally { Pop-Location }

    Push-Location (Join-Path $Root 'apps\admin_panel')
    try {
      if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { throw 'npm não encontrado.' }
      & npm install --package-lock-only --ignore-scripts --no-audit --no-fund
      if ($LASTEXITCODE -ne 0) { throw "npm não conseguiu gerar package-lock.json (exit code $LASTEXITCODE)." }
    } finally {
      Pop-Location
    }

    Invoke-RiderXPython @('.\scripts\write_lockfile_manifest_10_42.py')
    Invoke-RiderXPython @('.\scripts\verify_release_candidate_10_42.py','--strict-lockfiles','--enforce-functional-baseline')
  } catch {
    Restore-LockfileState -BackupRoot $lockBackup -State $lockState -Paths $lockPaths
    throw
  }

  $status = 'success'
  Write-Host 'Lockfiles da Etapa 10.42 RC1.1 gerados e validados.' -ForegroundColor Green
} catch {
  $errorMessage = $_.Exception.Message
  Write-Host "[FAIL] $errorMessage" -ForegroundColor Red
  throw
} finally {
  if ($lockBackup) { Remove-Item -LiteralPath $lockBackup -Recurse -Force -ErrorAction SilentlyContinue }
  $report = [ordered]@{
    stage = '10.42'
    releaseCandidate = 'RC1.1'
    startedAt = $startedAt.ToString('o')
    finishedAt = [DateTimeOffset]::UtcNow.ToString('o')
    status = $status
    javaHome = $javaHome
    error = $errorMessage
  }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $GenerationReport) | Out-Null
  $report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $GenerationReport -Encoding utf8
}
