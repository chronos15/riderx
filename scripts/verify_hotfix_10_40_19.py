from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DRIVER = ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart"
PUBSPEC = ROOT / "apps/driver_app/pubspec.yaml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_19_DRIVER_CARD_VERTICAL_CLIENTE.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_19_driver_vertical_client.ps1"
MANIFEST = ROOT / "MANIFEST_HOTFIX_10_40_19.txt"

for path in [DRIVER, PUBSPEC, README, RUNNER, MANIFEST]:
    if not path.exists():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

driver = DRIVER.read_text(encoding="utf-8")
pubspec = PUBSPEC.read_text(encoding="utf-8")

checks = {
    "busca na esquerda": all(token in driver for token in [
        "top: safeTop + 78,",
        "left: 12,",
        "width: 122,",
        "child: _DriverSearchMetricsCard(controller: controller)",
    ]),
    "corrida na esquerda": all(token in driver for token in [
        "top: safeTop + 146,",
        "width: 126,",
        "child: _DriverRideMetricsCard(controller: controller)",
    ]),
    "métrica vertical": "class _DriverVerticalMetricItem" in driver,
    "divisor vertical": "class _DriverVerticalMetricDivider" in driver,
    "nome do cliente": "final clientName = _clientName(controller.activeClientData);" in driver,
    "fallback de nome": "return 'Cliente';" in driver,
    "iniciais do cliente": "final clientInitials = _clientInitials(clientName);" in driver,
    "endereço preservado": "child: Text(\n                    target," in driver,
    "distância preservada": "math.max(0, distance).toStringAsFixed(1)" in driver,
    "detalhes preservados": "Icons.more_horiz_rounded" in driver and "onMore" in driver,
    "ações preservadas": all(token in driver for token in [
        "markArrivedAtPickup()",
        "_requestBoardingCodeAndStart(context)",
        "_requestFinishRide(context)",
    ]),
    "versão motorista": "version: 1.0.32+48" in pubspec,
}

for label, ok in checks.items():
    if not ok:
        raise SystemExit(f"Falha: {label}")

for class_name in [
    "_DriverSearchMetricsCard",
    "_DriverRideMetricsCard",
    "_DriverVerticalMetricItem",
    "_DriverVerticalMetricDivider",
    "_CompactDriverRideCard",
]:
    count = driver.count(f"class {class_name}")
    if count != 1:
        raise SystemExit(f"Classe {class_name} aparece {count} vez(es)")

# Verificação estrutural de delimitadores, ignorando comentários e strings.
stack = []
pairs = {")": "(", "]": "[", "}": "{"}
i = 0
state = "code"
quote = ""
triple = False
while i < len(driver):
    char = driver[i]
    nxt = driver[i + 1] if i + 1 < len(driver) else ""
    if state == "code":
        if char == "/" and nxt == "/":
            state = "line"
            i += 2
            continue
        if char == "/" and nxt == "*":
            state = "block"
            i += 2
            continue
        if char in ("'", '"'):
            quote = char
            triple = driver[i:i + 3] == char * 3
            state = "string"
            i += 3 if triple else 1
            continue
        if char in "([{":
            stack.append(char)
        elif char in ")]}":
            if not stack or stack[-1] != pairs[char]:
                raise SystemExit(f"Delimitador inválido: {char} na posição {i}")
            stack.pop()
    elif state == "line":
        if char == "\n":
            state = "code"
    elif state == "block":
        if char == "*" and nxt == "/":
            state = "code"
            i += 2
            continue
    elif state == "string":
        if char == "\\":
            i += 2
            continue
        if triple:
            if driver[i:i + 3] == quote * 3:
                state = "code"
                i += 3
                continue
        elif char == quote:
            state = "code"
    i += 1

if stack:
    raise SystemExit(f"Delimitadores não fechados: {stack[-10:]}")

print("Hotfix 10.40.19 validado: resumo vertical à esquerda e cliente no card inferior.")
