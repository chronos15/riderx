Set-StrictMode -Version Latest

function Get-RiderXFlutterCommand {
  if (Get-Command fvm -ErrorAction SilentlyContinue) {
    return [pscustomobject]@{ Executable = 'fvm'; Prefix = @('flutter') }
  }
  if (Get-Command flutter -ErrorAction SilentlyContinue) {
    return [pscustomobject]@{ Executable = 'flutter'; Prefix = @() }
  }
  throw 'Flutter/FVM não encontrado. Instale o Flutter 3.38.6 ou use FVM.'
}

function Invoke-RiderXFlutter {
  param([Parameter(Mandatory=$true)][string[]]$Arguments)
  $command = Get-RiderXFlutterCommand
  & $command.Executable @($command.Prefix + $Arguments)
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter falhou: $($Arguments -join ' ')"
  }
}

function Get-RiderXJavaMajor {
  param([Parameter(Mandatory=$true)][string]$JavaExecutable)
  if (-not (Test-Path -LiteralPath $JavaExecutable -PathType Leaf)) { return $null }
  $output = (& $JavaExecutable -version 2>&1 | Out-String)
  if ($LASTEXITCODE -ne 0) { return $null }
  if ($output -match 'version\s+"(?:1\.)?(\d+)') { return [int]$Matches[1] }
  if ($output -match '(?:openjdk|java)\s+(\d+)') { return [int]$Matches[1] }
  return $null
}

function Add-RiderXJavaCandidate {
  param(
    [Parameter(Mandatory=$true)][System.Collections.Generic.List[string]]$Candidates,
    [AllowNull()][AllowEmptyString()][string]$Path
  )
  if ([string]::IsNullOrWhiteSpace($Path)) { return }
  $clean = $Path.Trim().Trim('"')
  if ($clean.EndsWith('bin\java.exe', [System.StringComparison]::OrdinalIgnoreCase)) {
    $clean = Split-Path -Parent (Split-Path -Parent $clean)
  } elseif ($clean.EndsWith('bin', [System.StringComparison]::OrdinalIgnoreCase)) {
    $clean = Split-Path -Parent $clean
  }
  if (-not $Candidates.Contains($clean)) { [void]$Candidates.Add($clean) }
}

function Resolve-RiderXJavaHome {
  param([int]$RequiredMajor = 21)
  $candidates = [System.Collections.Generic.List[string]]::new()

  foreach ($name in @('JAVA_HOME','JAVA_HOME_21_X64','JDK_HOME','ANDROID_STUDIO_JDK','STUDIO_JDK')) {
    Add-RiderXJavaCandidate -Candidates $candidates -Path ([Environment]::GetEnvironmentVariable($name, 'Process'))
    Add-RiderXJavaCandidate -Candidates $candidates -Path ([Environment]::GetEnvironmentVariable($name, 'User'))
    Add-RiderXJavaCandidate -Candidates $candidates -Path ([Environment]::GetEnvironmentVariable($name, 'Machine'))
  }

  $javaCommand = Get-Command java.exe -ErrorAction SilentlyContinue
  if ($javaCommand) { Add-RiderXJavaCandidate -Candidates $candidates -Path $javaCommand.Source }

  foreach ($fixed in @(
    "$env:ProgramFiles\Android\Android Studio\jbr",
    "$env:ProgramFiles\Android\Android Studio\jre",
    "${env:ProgramFiles(x86)}\Android\Android Studio\jbr",
    "$env:LOCALAPPDATA\Programs\Android Studio\jbr"
  )) {
    Add-RiderXJavaCandidate -Candidates $candidates -Path $fixed
  }

  foreach ($pattern in @(
    "$env:ProgramFiles\Java\jdk-21*",
    "$env:ProgramFiles\Eclipse Adoptium\jdk-21*",
    "$env:ProgramFiles\Microsoft\jdk-21*",
    "$env:ProgramFiles\Amazon Corretto\jdk21*",
    "$env:USERPROFILE\.jdks\*21*"
  )) {
    Get-ChildItem -Path $pattern -Directory -ErrorAction SilentlyContinue | ForEach-Object {
      Add-RiderXJavaCandidate -Candidates $candidates -Path $_.FullName
    }
  }

  try {
    $flutter = Get-RiderXFlutterCommand
    $doctor = (& $flutter.Executable @($flutter.Prefix + @('doctor','-v')) 2>&1 | Out-String)
    foreach ($match in [regex]::Matches($doctor, '(?im)Java binary at:\s*(.+?java\.exe)\s*$')) {
      Add-RiderXJavaCandidate -Candidates $candidates -Path $match.Groups[1].Value
    }
  } catch {
    # O diagnóstico Flutter é apenas uma fonte adicional de candidatos.
  }

  foreach ($candidate in $candidates) {
    $javaExe = Join-Path $candidate 'bin\java.exe'
    $major = Get-RiderXJavaMajor -JavaExecutable $javaExe
    if ($major -eq $RequiredMajor) { return $candidate }
  }

  $details = @()
  foreach ($candidate in $candidates) {
    $javaExe = Join-Path $candidate 'bin\java.exe'
    $major = Get-RiderXJavaMajor -JavaExecutable $javaExe
    if ($major) { $details += "$candidate (Java $major)" }
  }
  $found = if ($details.Count -gt 0) { $details -join '; ' } else { 'nenhum JDK utilizável encontrado' }
  throw "Java $RequiredMajor não encontrado. Detectado: $found. Instale um JDK 21 ou configure JAVA_HOME antes de continuar."
}

function Initialize-RiderXJava {
  param([int]$RequiredMajor = 21)
  $home = Resolve-RiderXJavaHome -RequiredMajor $RequiredMajor
  $bin = Join-Path $home 'bin'
  $env:JAVA_HOME = $home

  $parts = @($env:Path -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
  $parts = @($parts | Where-Object { $_.TrimEnd('\') -ne $bin.TrimEnd('\') })
  $env:Path = ($bin + ';' + ($parts -join ';')).TrimEnd(';')

  foreach ($name in @('JAVA_HOME','Path','JAVA_OPTS','GRADLE_OPTS')) {
    $value = [Environment]::GetEnvironmentVariable($name, 'Process')
    if ($value -and $value -match "[`r`n]") {
      throw "A variável $name contém quebra de linha e pode corromper scripts .bat. Corrija-a antes de continuar."
    }
  }

  $major = Get-RiderXJavaMajor -JavaExecutable (Join-Path $home 'bin\java.exe')
  if ($major -ne $RequiredMajor) { throw "JAVA_HOME resolvido para uma versão inesperada: $home" }
  Write-Host "[OK] Java $major: $home" -ForegroundColor Green
  return $home
}

function Normalize-RiderXBatchFile {
  param([Parameter(Mandatory=$true)][string]$Path)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Arquivo batch não encontrado: $Path" }
  $bytes = [System.IO.File]::ReadAllBytes($Path)
  $text = [System.Text.Encoding]::UTF8.GetString($bytes)
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
  $text = $text.Replace("`r`n", "`n").Replace("`r", "`n").TrimEnd("`n") + "`n"
  $text = $text.Replace("`n", "`r`n")
  [System.IO.File]::WriteAllText($Path, $text, [System.Text.Encoding]::ASCII)
}

function Invoke-RiderXPython {
  param([Parameter(Mandatory=$true)][string[]]$Arguments)
  if (Get-Command py -ErrorAction SilentlyContinue) {
    & py -3 @Arguments
  } elseif (Get-Command python -ErrorAction SilentlyContinue) {
    & python @Arguments
  } elseif (Get-Command python3 -ErrorAction SilentlyContinue) {
    & python3 @Arguments
  } else {
    throw 'Python 3 não encontrado.'
  }
  if ($LASTEXITCODE -ne 0) { throw "Python falhou: $($Arguments -join ' ')" }
}
