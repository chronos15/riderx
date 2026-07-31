from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt"
DART = ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart"
PUBSPEC = ROOT / "apps/driver_app/pubspec.yaml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_26_OVERLAYS_TRAIL_PUCK.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_26_overlays_trail_puck.ps1"
MANIFEST = ROOT / "MANIFEST_HOTFIX_10_40_26.txt"
MARKER = ROOT / "HOTFIX_10_40_26_APPLIED.txt"

for path in (NATIVE, DART, PUBSPEC, README, RUNNER, MANIFEST, MARKER):
    if not path.is_file():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

native = NATIVE.read_text(encoding="utf-8")
dart = DART.read_text(encoding="utf-8")
pubspec = PUBSPEC.read_text(encoding="utf-8")
runner = RUNNER.read_text(encoding="utf-8")
readme = README.read_text(encoding="utf-8")

checks = {
    "versão motorista": "version: 1.0.39+55" in pubspec,
    "wrapper de auto-fade": "class _NavigationAutoFade extends StatelessWidget" in dart,
    "opacidade residual": "opacity: active ? 1 : .05" in dart,
    "ignora toque quando oculto": "ignoring: !active" in dart,
    "toque reativa overlays": "onPointerDown: (_) => onInteraction()" in dart,
    "banner superior incluído": "child: _NavigationBanner(controller: controller)" in dart,
    "card Faltam incluído": "child: _DriverRideMetricsCard(controller: controller)" in dart,
    "coluna direita incluída": "child: _NavigationActionRail(" in dart,
    "card inferior incluído": "child: _CompactDriverRideCard(" in dart,
    "timer de cinco segundos": "Timer(const Duration(seconds: 5)" in dart,
    "Live Nav informa seta": "mapa Standard 3D e seta nativa" in dart,
    "seta 2D única": "locationPuck = LocationPuck2D(" in native,
    "sem puck 3D ativo": "LocationPuck3D(" not in native,
    "course preservado": "puckBearing = PuckBearing.COURSE" in native,
    "camada de rastro": "riderx-native-route-base" in native,
    "camada restante": "riderx-native-route-remaining" in native,
    "manager restante": "private var remainingRouteManager" in native,
    "rastro transparente": ".withLineOpacity(if (darkTheme) 0.25 else 0.21)" in native,
    "rota restante opaca": ".withLineOpacity(1.0)" in native,
    "progresso por posição": "scheduleProgressRouteRender(nearest.segmentIndex, location)" in native,
    "cadência protege frames": "lastProgressRenderAtMillis >= 1_450L" in native,
    "deslocamento mínimo": "movedSinceRender >= 12.0" in native,
    "paleta clara única": "Color.rgb(96, 58, 243)" in native and "Color.rgb(163, 44, 230)" in native,
    "paleta escura única": "Color.rgb(242, 112, 22)" in native and "Color.rgb(255, 176, 32)" in native,
    "reroute preservado": "navigation.setRerouteEnabled(true)" in native,
    "watchdog preservado": "private fun monitorRouteCorridor(location: Location)" in native,
    "runner valida": "verify_hotfix_10_40_26.py" in runner,
    "README descreve rastro": "breadcrumb do caminho realmente percorrido" in readme,
    "breadcrumb local": "private val traveledTrailPoints = ArrayList<Point>()" in native,
    "breadcrumb preserva reroute": "traveledTrailPoints.clear()" in native and native.count("traveledTrailPoints.clear()") == 2,
}

failed = [name for name, ok in checks.items() if not ok]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))

# Evita regressão para o modelo GLB que estava invertido.
for forbidden in (
    "modelUri = \"asset://riderx_navigation_car.glb\"",
    "modelRotation = listOf(",
    "modelScaleMode = ModelScaleMode.VIEWPORT",
):
    if forbidden in native:
        raise SystemExit(f"Puck 3D antigo reapareceu: {forbidden}")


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
            elif ch in ")]}":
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
validate_delimiters(runner, "run_hotfix_10_40_26_overlays_trail_puck.ps1")

try:
    import yaml  # type: ignore
except ImportError:
    yaml = None
if yaml is not None:
    parsed = yaml.safe_load(pubspec)
    if parsed.get("version") != "1.0.39+55":
        raise SystemExit("Versão YAML divergente")

print(
    f"Hotfix 10.40.26 validado: {len(checks)} verificações de overlays, "
    "rastro progressivo, paleta única e seta nativa."
)
