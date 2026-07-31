from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
HOME = ROOT / "apps/client_app/lib/views/home/client_home_page.dart"
APP = ROOT / "apps/client_app/lib/app.dart"
MAIN = ROOT / "apps/client_app/lib/main.dart"
PUBSPEC = ROOT / "apps/client_app/pubspec.yaml"
LIGHT_STYLE = ROOT / "apps/client_app/android/app/src/main/res/values/styles.xml"
DARK_STYLE = ROOT / "apps/client_app/android/app/src/main/res/values-night/styles.xml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_17_CLIENT_GLASS_SAFE_AREA.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_17_client_glass_safe_area.ps1"

for path in [HOME, APP, MAIN, PUBSPEC, LIGHT_STYLE, DARK_STYLE, README, RUNNER]:
    if not path.exists():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

source = HOME.read_text(encoding="utf-8")
app_source = APP.read_text(encoding="utf-8")
main_source = MAIN.read_text(encoding="utf-8")
pubspec = PUBSPEC.read_text(encoding="utf-8")

checks = {
    "superfície glass": "class _TrackingGlassSurface" in source,
    "blur": "ui.ImageFilter.blur(sigmaX: 13, sigmaY: 13)" in source,
    "opacidade clara": "Colors.white.withOpacity(.78)" in source,
    "opacidade escura": "const Color(0xFF10131A).withOpacity(.66)" in source,
    "SafeArea do mapa": "body: SafeArea(" in source and "top: true" in source,
    "card superior": "class _RideTrackingMetricsCard" in source,
    "card inferior": "class _CompactDriverTrackingCard" in source,
    "mapa nativo preservado": "NativeDriverTrackingMap(" in source,
    "2D/3D preservado": "_clientRideMap3D" in source,
    "recentralização manual": "_driverTrackingMapController.recenter()" in source,
    "sem acompanhamento automático no fallback": "followVehicle: false" in source,
    "system UI por tema": "AnnotatedRegion<SystemUiOverlayStyle>" in app_source,
    "barras Android habilitadas": "SystemUiMode.manual" in main_source,
    "versão cliente": "version: 1.0.28+43" in pubspec,
}

for label, ok in checks.items():
    if not ok:
        raise SystemExit(f"Falha: {label}")

for style_file in [LIGHT_STYLE, DARK_STYLE]:
    ET.parse(style_file)
    content = style_file.read_text(encoding="utf-8")
    for token in [
        "android:statusBarColor",
        "android:navigationBarColor",
        "android:windowDrawsSystemBarBackgrounds",
        "android:windowLayoutInDisplayCutoutMode",
    ]:
        if token not in content:
            raise SystemExit(f"Tema Android incompleto: {style_file.relative_to(ROOT)} -> {token}")

if source.count("class _TrackingGlassSurface") != 1:
    raise SystemExit("Superfície glass duplicada")
if source.count("class _RideTrackingMetricsCard") != 1:
    raise SystemExit("Card superior duplicado")
if source.count("class _CompactDriverTrackingCard") != 1:
    raise SystemExit("Card inferior duplicado")
if source.count("void dispose()") != 1:
    raise SystemExit("Quantidade inesperada de dispose() em client_home_page.dart")

# Validação simples de delimitadores Dart, ignorando comentários e strings.
stack = []
pairs = {")": "(", "]": "[", "}": "{"}
i = 0
state = "code"
quote = ""
triple = False
while i < len(source):
    c = source[i]
    n = source[i + 1] if i + 1 < len(source) else ""
    if state == "code":
        if c == "/" and n == "/":
            state = "line"
            i += 2
            continue
        if c == "/" and n == "*":
            state = "block"
            i += 2
            continue
        if c in ("'", '"'):
            quote = c
            if source[i:i + 3] == c * 3:
                triple = True
                state = "string"
                i += 3
                continue
            triple = False
            state = "string"
            i += 1
            continue
        if c in "([{":
            stack.append(c)
        elif c in ")]}":
            if not stack or stack[-1] != pairs[c]:
                raise SystemExit(f"Delimitador inválido: {c}")
            stack.pop()
    elif state == "line":
        if c == "\n":
            state = "code"
    elif state == "block":
        if c == "*" and n == "/":
            state = "code"
            i += 2
            continue
    elif state == "string":
        if c == "\\":
            i += 2
            continue
        if triple:
            if source[i:i + 3] == quote * 3:
                state = "code"
                i += 3
                continue
        elif c == quote:
            state = "code"
    i += 1

if stack:
    raise SystemExit(f"Delimitadores não fechados: {stack[-10:]}")

print("Hotfix 10.40.17 validado: glassmorphism e Safe Area ativos; mapa preservado.")
