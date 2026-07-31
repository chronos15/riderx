from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "apps/client_app/lib/views/home/client_home_page.dart"
DRIVER = ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart"
CLIENT_PUBSPEC = ROOT / "apps/client_app/pubspec.yaml"
DRIVER_PUBSPEC = ROOT / "apps/driver_app/pubspec.yaml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_18_BUSCA_CLEAN_CLIENT_DRIVER.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_18_clean_search_ui.ps1"
MANIFEST = ROOT / "MANIFEST_HOTFIX_10_40_18.txt"

for path in [CLIENT, DRIVER, CLIENT_PUBSPEC, DRIVER_PUBSPEC, README, RUNNER, MANIFEST]:
    if not path.exists():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

client = CLIENT.read_text(encoding="utf-8")
driver = DRIVER.read_text(encoding="utf-8")
client_pubspec = CLIENT_PUBSPEC.read_text(encoding="utf-8")
driver_pubspec = DRIVER_PUBSPEC.read_text(encoding="utf-8")

checks = {
    "cliente detecta searching": "final showSearchCleanUi = activeStatus == 'searching';" in client,
    "cliente card métricas busca": "class _RideSearchMetricsCard" in client,
    "cliente card status busca": "class _CompactSearchStatusCard" in client,
    "cliente valor": "label: 'Valor'" in client,
    "cliente distância": "label: 'Distância'" in client,
    "cliente tempo busca": "label: 'Tempo de busca'" in client,
    "cliente aumento de raio": "Aumentando espaço de busca" in client,
    "cliente motoristas próximos": "Chamando motoristas próximos" in client,
    "cliente detalhes por reticências": "Icons.more_horiz_rounded" in client,
    "cliente regras search atuais": "ride.searchProgress" in client and "ride.searchRadiusLabel" in client,
    "cliente navegação preservada": "NativeDriverTrackingMap(" in client,
    "cliente 2D/3D preservado": "_clientRideMap3D" in client,
    "cliente recenter manual": "_driverTrackingMapController.recenter()" in client,
    "motorista glass": "class _DriverGlassSurface" in driver,
    "motorista busca online clean": "class _CompactDriverSearchCard" in driver,
    "motorista métricas online": "class _DriverSearchMetricsCard" in driver,
    "motorista chamada clean": "class _IncomingOfferMetricsCard" in driver,
    "motorista corrida compacta": "class _CompactDriverRideCard" in driver,
    "motorista métricas corrida": "class _DriverRideMetricsCard" in driver,
    "motorista ações preservadas": all(token in driver for token in [
        "markArrivedAtPickup()",
        "_requestBoardingCodeAndStart(context)",
        "_requestFinishRide(context)",
    ]),
    "motorista detalhes completos": "_showActiveDriverRideDetails" in driver and "_showDriverIdleDetails" in driver,
    "motorista chamada aceite": "acceptIncomingRide()" in driver,
    "motorista chamada dispensar": "snoozeIncomingOffer()" in driver,
    "versão cliente": "version: 1.0.29+44" in client_pubspec,
    "versão motorista": "version: 1.0.31+47" in driver_pubspec,
}

for label, ok in checks.items():
    if not ok:
        raise SystemExit(f"Falha: {label}")

for source, label in [(client, "client_home_page.dart"), (driver, "driver_operation_page.dart")]:
    stack = []
    pairs = {")": "(", "]": "[", "}": "{"}
    i = 0
    state = "code"
    quote = ""
    triple = False
    while i < len(source):
        char = source[i]
        next_char = source[i + 1] if i + 1 < len(source) else ""
        if state == "code":
            if char == "/" and next_char == "/":
                state = "line"
                i += 2
                continue
            if char == "/" and next_char == "*":
                state = "block"
                i += 2
                continue
            if char in ("'", '"'):
                quote = char
                if source[i:i + 3] == char * 3:
                    triple = True
                    state = "string"
                    i += 3
                    continue
                triple = False
                state = "string"
                i += 1
                continue
            if char in "([{":
                stack.append(char)
            elif char in ")]}:":
                if char == ":":
                    i += 1
                    continue
                if not stack or stack[-1] != pairs[char]:
                    raise SystemExit(f"Delimitador inválido em {label}: {char}")
                stack.pop()
        elif state == "line":
            if char == "\n":
                state = "code"
        elif state == "block":
            if char == "*" and next_char == "/":
                state = "code"
                i += 2
                continue
        elif state == "string":
            if char == "\\":
                i += 2
                continue
            if triple:
                if source[i:i + 3] == quote * 3:
                    state = "code"
                    i += 3
                    continue
            elif char == quote:
                state = "code"
        i += 1
    if stack:
        raise SystemExit(f"Delimitadores não fechados em {label}: {stack[-10:]}")

for class_name, source in [
    ("_RideSearchMetricsCard", client),
    ("_CompactSearchStatusCard", client),
    ("_DriverGlassSurface", driver),
    ("_DriverSearchMetricsCard", driver),
    ("_CompactDriverSearchCard", driver),
    ("_IncomingOfferMetricsCard", driver),
    ("_DriverRideMetricsCard", driver),
    ("_CompactDriverRideCard", driver),
]:
    count = source.count(f"class {class_name}")
    if count != 1:
        raise SystemExit(f"Classe {class_name} aparece {count} vez(es)")

print("Hotfix 10.40.18 validado: busca clean no Cliente e informações clean no Motorista.")
