from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
DRIVER = ROOT / "apps" / "driver_app"
errors: list[str] = []


def require(path: Path, needles=(), forbidden=()):
    if not path.exists():
        errors.append(f"AUSENTE: {path.relative_to(ROOT)}")
        return ""
    text = path.read_text(encoding="utf-8", errors="replace")
    for needle in needles:
        if needle not in text:
            errors.append(f"CONTEUDO AUSENTE em {path.relative_to(ROOT)}: {needle}")
    for needle in forbidden:
        if needle in text:
            errors.append(f"CONTEUDO INDESEJADO em {path.relative_to(ROOT)}: {needle}")
    return text


require(
    DRIVER / "android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    [
        "private var buildings3DController: RiderXMap3DBuildingsController? = null",
        "readArgumentState(initialArguments)",
        "if (!mapConfigured) return",
        "buildings3DController?.setEnabled(is3D)",
        "buildings3DController?.bind(style, enabled = is3D)",
    ],
    [
        "private lateinit var buildings3DController",
        "applyArguments(initialArguments, reloadStyle = false)",
        "buildings3DController.setEnabled(is3D)",
    ],
)
require(
    DRIVER / "lib/widgets/native_free_drive_navigation_map.dart",
    [
        "Timer? _loadingWatchdog",
        "void _armLoadingWatchdog()",
        "Duration(seconds: 20)",
        "_loadingWatchdog?.cancel()",
    ],
)
require(
    DRIVER / "android/app/src/main/res/values/styles.xml",
    ["Theme.MaterialComponents.Light.NoActionBar"],
    ["@android:style/Theme.Light.NoTitleBar"],
)
require(
    DRIVER / "android/app/src/main/res/values-night/styles.xml",
    ["Theme.MaterialComponents.DayNight.NoActionBar"],
    ["@android:style/Theme.Black.NoTitleBar"],
)
require(DRIVER / "pubspec.yaml", ["version: 1.0.27+43"])

for rel in [
    "android/app/src/main/res/values/styles.xml",
    "android/app/src/main/res/values-night/styles.xml",
]:
    path = DRIVER / rel
    try:
        ET.parse(path)
    except Exception as exc:
        errors.append(f"XML INVALIDO em {path.relative_to(ROOT)}: {exc}")

if errors:
    print("Hotfix 10.40.11: FALHOU")
    for error in errors:
        print(" -", error)
    sys.exit(1)

print("Hotfix 10.40.11: validacao estrutural OK")
