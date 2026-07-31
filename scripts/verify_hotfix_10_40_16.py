from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
HOME = ROOT / "apps/client_app/lib/views/home/client_home_page.dart"
PUBSPEC = ROOT / "apps/client_app/pubspec.yaml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_16_CLIENT_TRACKING_UI.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_16_client_tracking_ui.ps1"

required = [
    HOME,
    PUBSPEC,
    README,
    RUNNER,
]
for path in required:
    if not path.exists():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

source = HOME.read_text(encoding="utf-8")
checks = {
    "card superior": "class _RideTrackingMetricsCard" in source,
    "card inferior": "class _CompactDriverTrackingCard" in source,
    "bottom sheet detalhado": "class _ActiveRideDetailsSheet" in source,
    "gatilho tracking": "showCompactTrackingUi" in source,
    "modal detalhes": "_showActiveRideDetails" in source,
    "2D/3D preservado": "_clientRideMap3D" in source,
    "recentralização manual preservada": "_driverTrackingMapController.recenter()" in source,
    "mapa nativo preservado": "NativeDriverTrackingMap(" in source,
    "sem follow automático no fallback": "followVehicle: false" in source,
    "versão cliente": "version: 1.0.27+42" in PUBSPEC.read_text(encoding="utf-8"),
}

for label, ok in checks.items():
    if not ok:
        raise SystemExit(f"Falha: {label}")

if source.count("class _RideTrackingMetricsCard") != 1:
    raise SystemExit("Card superior duplicado")
if source.count("class _CompactDriverTrackingCard") != 1:
    raise SystemExit("Card inferior duplicado")
if source.count("class _ActiveRideDetailsSheet") != 1:
    raise SystemExit("Sheet detalhado duplicado")
if source.count("void dispose()") != 1:
    raise SystemExit("Quantidade inesperada de dispose() em client_home_page.dart")

# Verificação simples de delimitadores, ignorando strings e comentários.
stack = []
pairs = {')': '(', ']': '[', '}': '{'}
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

print("Hotfix 10.40.16 validado: UI nova aplicada sem alterar o motor do mapa.")
