from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
DRIVER = ROOT / "apps" / "driver_app"
errors: list[str] = []


def require(path: Path, needles=(), forbidden=()):
    if not path.exists():
        errors.append(f"AUSENTE: {path.relative_to(ROOT)}")
        return
    text = path.read_text(encoding="utf-8", errors="replace")
    for needle in needles:
        if needle not in text:
            errors.append(f"CONTEUDO AUSENTE em {path.relative_to(ROOT)}: {needle}")
    for needle in forbidden:
        if needle in text:
            errors.append(f"CONTEUDO INDESEJADO em {path.relative_to(ROOT)}: {needle}")


require(
    DRIVER / "android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    [
        "MapInitOptions(",
        "textureView = true",
        "styleUri = null",
        "configureMapWhenAttached()",
        '"mapReady"',
        '"mapError"',
        "NavigationStyles.NAVIGATION_DAY_STYLE",
        "NavigationStyles.NAVIGATION_NIGHT_STYLE",
    ],
    ["private val mapView = MapView(activity)"],
)
require(
    DRIVER / "lib/widgets/native_free_drive_navigation_map.dart",
    [
        "bool _mapReady = false",
        "Carregando navegação...",
        "case 'mapReady':",
        "case 'mapError':",
        "invokeMapMethod<String, dynamic>('getState')",
    ],
)
require(
    DRIVER / "android/app/build.gradle.kts",
    ['ndkVersion = "27.0.12077973"', "minSdk = 24"],
    ["ndkVersion = flutter.ndkVersion", "minSdk = flutter.minSdkVersion"],
)
require(DRIVER / "pubspec.yaml", ["version: 1.0.26+42"])

if errors:
    print("Hotfix 10.40.10: FALHOU")
    for error in errors:
        print(" -", error)
    sys.exit(1)

print("Hotfix 10.40.10: validação estrutural OK")
