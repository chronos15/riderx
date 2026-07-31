from __future__ import annotations

from pathlib import Path
import re
import struct

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt"
DART = ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart"
PUBSPEC = ROOT / "apps/driver_app/pubspec.yaml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_25_CONTROLES_REROUTE.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_25_controls_reroute.ps1"
MANIFEST = ROOT / "MANIFEST_HOTFIX_10_40_25.txt"
MARKER = ROOT / "HOTFIX_10_40_25_APPLIED.txt"
MODEL = ROOT / "apps/driver_app/android/app/src/main/assets/riderx_navigation_car.glb"

for path in (NATIVE, DART, PUBSPEC, README, RUNNER, MANIFEST, MARKER, MODEL):
    if not path.is_file():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

native = NATIVE.read_text(encoding="utf-8")
dart = DART.read_text(encoding="utf-8")
pubspec = PUBSPEC.read_text(encoding="utf-8")
runner = RUNNER.read_text(encoding="utf-8")
readme = README.read_text(encoding="utf-8")

checks = {
    "versão motorista": "version: 1.0.38+54" in pubspec,
    "opacidade 95%": "opacity: controlsActive ? 1 : .05" in dart,
    "timer de cinco segundos": "Timer(const Duration(seconds: 5)" in dart,
    "toque no mapa reativa": "_handleNavigationMapTap" in dart and "_activateNavigationControls();" in dart,
    "gesto de câmera reativa": "void _handleNavigationCameraInteraction()" in dart,
    "top compartilhado": dart.count("top: navigationOverlayTop") >= 2,
    "recenter preserva espaço": "maintainSize: true" in dart and "ignoring: !showRecenter" in dart,
    "paleta única": "private fun routePalette(): RoutePalette" in native,
    "violeta RiderX": "Color.rgb(96, 58, 243)" in native and "Color.rgb(163, 44, 230)" in native,
    "laranja RiderX": "Color.rgb(242, 112, 22)" in native and "Color.rgb(255, 176, 32)" in native,
    "Live Nav na assinatura": '"native|$it|$darkTheme|$navigationMode|$liveNavigation"' in native,
    "puck 3D corrigido": "modelRotation = listOf(0.0f, 0.0f, 0.0f)" in native,
    "raw location guardada": "private var latestRawLocation: Location?" in native,
    "raw location monitora corredor": "monitorRouteCorridor(rawLocation)" in native,
    "puck usa enhanced": "presentEnhancedLocation(" in native and "locationMatcherResult.enhancedLocation" in native,
    "watchdog corredor": "private fun monitorRouteCorridor(location: Location)" in native,
    "distância segmento": "private fun pointToSegmentDistanceMeters(" in native,
    "desvio sustentado": "outsideFor >= 2_200L" in native,
    "reroute bruto recente": "val location = if (rerouting) rawLocation ?: enhancedLocation" in native,
    "bearing removido no reroute": "val useDepartureBearing = reason == \"initial\" || reason == \"destination_changed\"" in native,
    "timeout router": "mapView.postDelayed({" in native and "}, 6_000L)" in native,
    "request antiga invalidada": "requestAge < 4_500L" in native,
    "reroute nativo habilitado": "navigation.setRerouteEnabled(true)" in native,
    "Active Guidance preservada": "navigation.setNavigationRoutes(routes)" in native,
    "sincronização separada": "Executors.newSingleThreadExecutor()" in native,
    "runner cold start": "adb shell am force-stop $PackageName" in runner,
    "README explica raw/enhanced": "GPS bruto" in readme and "enhancedLocation" in readme,
}

failed = [name for name, ok in checks.items() if not ok]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))

# O puck não pode voltar para a rotação que deixava o modelo apontado ao contrário.
if "modelRotation = listOf(0.0f, 0.0f, 180.0f)" in native:
    raise SystemExit("Rotação antiga do puck 3D reapareceu")

# O watchdog deve usar GPS bruto. Se a posição aprimorada for usada para medir
# o corredor, o map matching pode esconder a saída de rota.
raw_body = re.search(
    r"override fun onNewRawLocation\(rawLocation: Location\) \{(?P<body>.*?)\n        \}",
    native,
    flags=re.S,
)
if not raw_body or "monitorRouteCorridor(rawLocation)" not in raw_body.group("body"):
    raise SystemExit("Watchdog não está conectado ao GPS bruto")


def validate_delimiters(source: str, label: str) -> None:
    stack: list[tuple[str, int]] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    i = 0
    state = "code"
    quote = ""
    triple = False
    while i < len(source):
        ch = source[i]
        nxt = source[i + 1] if i + 1 < len(source) else ""
        if state == "code":
            if ch == "/" and nxt == "/":
                state = "line"
                i += 2
                continue
            if ch == "/" and nxt == "*":
                state = "block"
                i += 2
                continue
            if ch in ("'", '"'):
                quote = ch
                triple = source[i:i + 3] == ch * 3
                state = "string"
                i += 3 if triple else 1
                continue
            if ch in "([{":
                stack.append((ch, i))
            elif ch in ")]}" :
                if not stack or stack[-1][0] != pairs[ch]:
                    raise SystemExit(f"Delimitador inválido em {label}: {ch}@{i}")
                stack.pop()
        elif state == "line":
            if ch == "\n":
                state = "code"
        elif state == "block":
            if ch == "*" and nxt == "/":
                state = "code"
                i += 2
                continue
        elif state == "string":
            if ch == "\\":
                i += 2
                continue
            if triple:
                if source[i:i + 3] == quote * 3:
                    state = "code"
                    i += 3
                    continue
            elif ch == quote:
                state = "code"
        i += 1
    if stack:
        raise SystemExit(f"Delimitadores não fechados em {label}: {stack[-5:]}")


validate_delimiters(native, "RiderXEmbeddedFreeDriveMap.kt")
validate_delimiters(dart, "driver_operation_page.dart")
validate_delimiters(runner, "run_hotfix_10_40_25_controls_reroute.ps1")

try:
    import yaml  # type: ignore
except ImportError:
    yaml = None
if yaml is not None:
    parsed = yaml.safe_load(pubspec)
    if parsed.get("version") != "1.0.38+54":
        raise SystemExit("Versão YAML divergente")

raw = MODEL.read_bytes()
if len(raw) < 20 or raw[:4] != b"glTF":
    raise SystemExit("Modelo GLB ausente ou inválido")
version = struct.unpack_from("<I", raw, 4)[0]
if version != 2:
    raise SystemExit(f"Versão GLB inesperada: {version}")

print(
    f"Hotfix 10.40.25 validado: {len(checks)} verificações de controles, "
    "paleta Live Nav., puck 3D e reroute local."
)
