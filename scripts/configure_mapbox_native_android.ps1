param(
  [Parameter(Mandatory = $true)]
  [ValidateNotNullOrEmpty()]
  [string]$DownloadsToken
)

$ErrorActionPreference = "Stop"

if ($DownloadsToken.StartsWith("pk.")) {
  throw "O token informado e publico (pk.*). Crie um token secreto sk.* com o escopo Downloads:Read."
}

if (-not $DownloadsToken.StartsWith("sk.")) {
  throw "Token Mapbox invalido. O token de download deve comecar com sk.*."
}

$GradleDirectory = Join-Path $HOME ".gradle"
$GradleProperties = Join-Path $GradleDirectory "gradle.properties"

New-Item -ItemType Directory -Force -Path $GradleDirectory | Out-Null

$Lines = @()
if (Test-Path $GradleProperties) {
  $Lines = Get-Content -Path $GradleProperties | Where-Object {
    $_ -notmatch '^\s*(MAPBOX_DOWNLOADS_TOKEN|SDK_REGISTRY_TOKEN)\s*='
  }
}

$Lines += "MAPBOX_DOWNLOADS_TOKEN=$DownloadsToken"
$Lines += "SDK_REGISTRY_TOKEN=$DownloadsToken"
$Content = ($Lines -join [Environment]::NewLine) + [Environment]::NewLine
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($GradleProperties, $Content, $Utf8NoBom)

Write-Host "Tokens de download Mapbox configurados em $GradleProperties" -ForegroundColor Green
Write-Host "O token nao foi gravado dentro do projeto." -ForegroundColor DarkGray
Write-Host "Agora execute no app motorista:" -ForegroundColor Cyan
Write-Host "  flutter clean"
Write-Host "  flutter pub get"
Write-Host "  flutter run"
