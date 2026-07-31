from __future__ import annotations

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]

FILES = {
    "options": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationOptions.kt",
    "native": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    "controller": ROOT / "apps/driver_app/lib/controllers/driver_controller.dart",
    "location": ROOT / "apps/driver_app/lib/services/location_service.dart",
    "page": ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart",
    "widget": ROOT / "apps/driver_app/lib/widgets/native_free_drive_navigation_map.dart",
    "pubspec": ROOT / "apps/driver_app/pubspec.yaml",
    "readme": ROOT / "README_HOTFIX_ETAPA_10_40_20_NAVEGACAO_FLUIDA_TEMPO_REAL.md",
    "runner": ROOT / "scripts/run_hotfix_10_40_20_driver_realtime_navigation.ps1",
    "manifest": ROOT / "MANIFEST_HOTFIX_10_40_20.txt",
}

for label, path in FILES.items():
    if not path.exists():
        raise SystemExit(f"Arquivo ausente ({label}): {path.relative_to(ROOT)}")

text = {label: path.read_text(encoding="utf-8") for label, path in FILES.items()}

checks = {
    "Mapbox mínimo 200 ms": ".minimumInterval(200L)" in text["options"],
    "Mapbox intervalo 300 ms": ".interval(300L)" in text["options"],
    "previsão do Navigator": ".navigatorPredictionMillis(1_200L)" in text["options"],
    "sensores Mapbox": ".enableSensors(true)" in text["options"],
    "puck 285 ms": "latLngTransitionOptions = { duration = 285L }" in text["native"],
    "bearing 220 ms": "bearingTransitionOptions = { duration = 220L }" in text["native"],
    "câmera só por configuração": "val cameraConfigurationChanged =" in text["native"],
    "câmera não reinicia por rota": "if (cameraConfigurationChanged)" in text["native"],
    "gradiente com 12 segmentos": "splitRouteForGradient(primary, 12)" in text["native"],
    "timer de UI": "Timer? _locationUiNotificationTimer;" in text["controller"],
    "throttle da UI": "void _notifyLocationUiThrottled()" in text["controller"],
    "UI ativa em 750 ms": "const Duration(milliseconds: 750)" in text["controller"],
    "upload ativo em 700 ms": "const Duration(milliseconds: 700)" in text["controller"],
    "commit de rota mais estável": "math.max(24.0, math.min(45.0" in text["controller"],
    "fallback de rota 5 segundos": "const Duration(milliseconds: 5000)" in text["controller"],
    "Geolocator Flutter em 500 ms": "navigation ? 500 : 1800" in text["location"],
    "Mapbox nativo é dono do movimento": "nativeLocationOwnsMovement" in text["page"],
    "selector evita GPS redundante": "nativeLocationOwnsMovement ? null : vehicleLat" in text["page"],
    "cache do payload": "Map<String, Object?>? _cachedPayload;" in text["widget"],
    "payload reaproveitado": "_payloadForCurrentState(context)" in text["widget"],
    "assinatura amostrada": "points.length ~/ 2" in text["widget"],
    "versão motorista": "version: 1.0.33+49" in text["pubspec"],
    "cold start no runner": "adb shell am force-stop $PackageName" in text["runner"],
}

for label, ok in checks.items():
    if not ok:
        raise SystemExit(f"Falha: {label}")

# Impede regressões que reintroduzem processamento por fix.
def extract_braced_block(source: str, marker: str) -> str:
    marker_pos = source.find(marker)
    if marker_pos < 0:
        raise SystemExit(f"Falha: marcador não encontrado: {marker}")
    open_pos = source.find("{", marker_pos)
    if open_pos < 0:
        raise SystemExit(f"Falha: bloco sem abertura: {marker}")
    depth = 0
    i = open_pos
    state = "code"
    quote = ""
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
                state = "string"
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return source[open_pos + 1:i]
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
            if ch == quote:
                state = "code"
        i += 1
    raise SystemExit(f"Falha: bloco não fechado: {marker}")


apply_args_body = extract_braced_block(
    text["native"],
    "private fun applyArguments(next: Map<*, *>, reloadStyle: Boolean)",
)
if "applyCameraMode(animate = true)" in apply_args_body:
    raise SystemExit("Falha: applyArguments ainda reinicia animação da câmera")

handle_position_body = extract_braced_block(
    text["controller"],
    "Future<void> _handlePosition(",
)
if "notifyListeners();" in handle_position_body:
    raise SystemExit("Falha: _handlePosition ainda chama notifyListeners diretamente")


def validate_delimiters(source: str, label: str) -> None:
    """Validação conservadora de (), [] e {}, ignorando strings/comentários."""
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
                    raise SystemExit(f"Delimitador inválido em {label}: {ch} na posição {i}")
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
        recent = ", ".join(f"{c}@{p}" for c, p in stack[-10:])
        raise SystemExit(f"Delimitadores não fechados em {label}: {recent}")


for label in ["options", "native", "controller", "location", "page", "widget"]:
    validate_delimiters(text[label], label)

# Validação YAML quando PyYAML estiver disponível.
try:
    import yaml  # type: ignore
except ImportError:
    yaml = None
if yaml is not None:
    parsed = yaml.safe_load(text["pubspec"])
    if parsed.get("version") != "1.0.33+49":
        raise SystemExit("Falha: versão YAML divergente")

print("Hotfix 10.40.20 validado: localização, câmera, payload e rebuilds otimizados.")
