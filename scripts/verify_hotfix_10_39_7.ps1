$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Assert-FileExists([string]$RelativePath) {
  $Path = Join-Path $Root $RelativePath
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "Arquivo ausente: $RelativePath"
  }
}

function Assert-Contains([string]$RelativePath, [string]$Needle) {
  Assert-FileExists $RelativePath
  $Path = Join-Path $Root $RelativePath
  $Content = Get-Content -LiteralPath $Path -Raw
  if (-not $Content.Contains($Needle)) {
    throw "Marcador '$Needle' não encontrado em $RelativePath"
  }
}

function Assert-Sha256([string]$RelativePath, [string]$ExpectedHash) {
  Assert-FileExists $RelativePath
  $Path = Join-Path $Root $RelativePath
  $ActualHash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
  if ($ActualHash -ne $ExpectedHash.ToUpperInvariant()) {
    throw "Hash diferente em $RelativePath. Esperado: $ExpectedHash. Atual: $ActualHash"
  }
}

Assert-FileExists "HOTFIX_10_39_7_APPLIED.txt"
Assert-Contains "apps/driver_app/android/app/src/main/AndroidManifest.xml" "RiderXFreeDriveActivity"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "MapboxNavigationApp.isSetup()"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "PuckBearing.COURSE"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "22,5.8"
Assert-Contains "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "ViewCompat.setBackgroundTintList"
Assert-Contains "apps/client_app/lib/controllers/map_controller.dart" "Ponto selecionado no mapa"
Assert-Contains "apps/client_app/lib/widgets/mapbox_app_map_view.dart" "cameraCenterY"

Assert-Sha256 "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt" "B417B3F215AE74629FA2759A82F52B630D608AFE2369E962173C1D92E99A7C7F"
Assert-Sha256 "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt" "3029C06948AB24235CCD7F7CD048FDEAFC5946808C80D1E6F6B3F6EE7BC152D1"
Assert-Sha256 "apps/driver_app/android/app/src/main/kotlin/com/example/uber_driver_app/MainActivity.kt" "91D99172775D566D3ABB93CA2E8442222C1A6D42083A7D6E259F3B6A69471CAF"
Assert-Sha256 "apps/driver_app/android/app/src/main/res/values/styles.xml" "69623B122A670A3E3E784B01E35FA5727D01C27CF22D087B4BEBCD46FF12E027"
Assert-Sha256 "apps/driver_app/android/app/src/main/res/layout/activity_riderx_navigation.xml" "9DC108D7502343424C24D7A64B307631A417A4970BE8C9460EC6A28AEC589417"
Assert-Sha256 "apps/driver_app/android/app/src/main/res/layout/activity_riderx_free_drive.xml" "2EDC5686C963D2440403B74B67655244E272E167D36B9D95D7301CBBBE002113"
Assert-Sha256 "apps/client_app/lib/controllers/map_controller.dart" "5D59B55393497DED345D3561D96FF2529E0A4CD5BE4E59D3F3CF6091CA5D3E64"
Assert-Sha256 "apps/client_app/lib/widgets/mapbox_app_map_view.dart" "B5EA834D806E1456647E858F981AB3D65A3C1244B8109055CAD42013E98FF345"

Write-Host "Hotfix 10.39.7 aplicado corretamente." -ForegroundColor Green
