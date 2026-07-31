from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
DRIVER = ROOT / "apps" / "driver_app"

checks = []

def require(path: Path, needles=()):
    if not path.exists():
        checks.append(f"AUSENTE: {path.relative_to(ROOT)}")
        return
    text = path.read_text(encoding="utf-8", errors="replace")
    for needle in needles:
        if needle not in text:
            checks.append(f"CONTEUDO AUSENTE em {path.relative_to(ROOT)}: {needle}")

require(
    DRIVER / "lib/widgets/native_free_drive_navigation_map.dart",
    [
        "riderx/embedded_free_drive_navigation",
        "AndroidView(",
        "cameraDetached",
        "routeSelected",
    ],
)
require(
    DRIVER / "lib/widgets/app_map_view.dart",
    [
        "NativeFreeDriveNavigationMap.isSupported",
        "return NativeFreeDriveNavigationMap(",
    ],
)
require(
    DRIVER / "android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    [
        "NavigationLocationProvider",
        "MapboxNavigationViewportDataSource",
        "latLngTransitionOptions = { duration = 220L }",
        "withLineColor(Color.rgb(38, 121, 255))",
    ],
)
require(
    DRIVER / "android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationOptions.kt",
    ["minimumInterval(250L)", "interval(400L)", "AccuracyLevel.HIGH"],
)
require(
    DRIVER / "android/app/src/main/kotlin/com/insiders/riderxdriver/MainActivity.kt",
    [
        "registerViewFactory(",
        "RiderXEmbeddedFreeDriveMapFactory",
        "RiderXNavigationOptions.build(this)",
    ],
)
require(
    DRIVER / "lib/views/home/driver_operation_page.dart",
    ["18.85 : 18.65", ": 16.65"],
)
require(DRIVER / "pubspec.yaml", ["version: 1.0.25+41"])

if checks:
    print("Hotfix 10.40.9: FALHOU")
    for check in checks:
        print(" -", check)
    sys.exit(1)

print("Hotfix 10.40.9: validação estrutural OK")
