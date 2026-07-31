from __future__ import annotations

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt"
PUBSPEC = ROOT / "apps/driver_app/pubspec.yaml"
README = ROOT / "README_HOTFIX_ETAPA_10_40_24_MAPBOX_COMMON_LOCATION.md"
RUNNER = ROOT / "scripts/run_hotfix_10_40_24_mapbox_common_location.ps1"
MANIFEST = ROOT / "MANIFEST_HOTFIX_10_40_24.txt"
MODEL = ROOT / "apps/driver_app/android/app/src/main/assets/riderx_navigation_car.glb"

for path in (NATIVE, PUBSPEC, README, RUNNER, MANIFEST, MODEL):
    if not path.is_file():
        raise SystemExit(f"Arquivo ausente: {path.relative_to(ROOT)}")

native = NATIVE.read_text(encoding="utf-8")
pubspec = PUBSPEC.read_text(encoding="utf-8")
runner = RUNNER.read_text(encoding="utf-8")
readme = README.read_text(encoding="utf-8")

checks = {
    "versão motorista": "version: 1.0.37+53" in pubspec,
    "Location Common importado": "import com.mapbox.common.location.Location" in native,
    "timestamp Common usado": "val fixTimestampMillis = enhancedLocation.timestamp" in native,
    "ordenação por timestamp": "fixTimestampMillis <= lastPresentedTimestampMillis" in native,
    "cópia via builder": "enhancedLocation.toBuilder().build()" in native,
    "speed anulável": "previous.speed ?: 0.0" in native and "enhancedLocation.speed ?: 0.0" in native,
    "precisão horizontal": "enhancedLocation.horizontalAccuracy" in native,
    "bearing anulável": "val previousBearing = previous.bearing" in native,
    "bearing copiado via builder": ".bearing(previousBearing)" in native,
    "distância Android estática": "android.location.Location.distanceBetween(" in native,
    "latitude e longitude Common": "from.latitude" in native and "to.longitude" in native,
    "puck local preservado": "navigationLocationProvider.changePosition(" in native,
    "Live Nav preservado": "LocationPuck3D(" in native and "liveNavigation -> Style.STANDARD" in native,
    "Active Guidance preservada": "navigation.setNavigationRoutes(routes)" in native,
    "reroute preservado": "navigation.setRerouteEnabled(true)" in native and "navigation.requestRoutes(" in native,
    "executor de sincronização preservado": "Executors.newSingleThreadExecutor()" in native,
    "runner faz clean": "Invoke-FvmFlutter @(\"clean\")" in runner,
    "runner força cold start": "adb shell am force-stop $PackageName" in runner,
    "README identifica tipo correto": "com.mapbox.common.location.Location" in readme,
}

failed = [name for name, ok in checks.items() if not ok]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))

# APIs exclusivas de android.location.Location que causaram a compilação não
# podem reaparecer no bloco que recebe LocationMatcherResult.enhancedLocation.
forbidden = {
    "elapsedRealtimeNanos": r"enhancedLocation\.elapsedRealtimeNanos",
    "construtor de cópia Android": r"Location\(enhancedLocation\)",
    "distanceTo Android": r"previous\.distanceTo\(enhancedLocation\)",
    "accuracy Android": r"enhancedLocation\.accuracy\b",
    "hasBearing Android": r"previous\.hasBearing\(\)",
}
for label, pattern in forbidden.items():
    if re.search(pattern, native):
        raise SystemExit(f"API incompatível reapareceu ({label})")

# Garante que o tipo anulável não volte a ser usado diretamente em maxOf/minOf.
nullable_misuses = [
    r"maxOf\(previous\.speed,\s*enhancedLocation\.speed\)",
    r"enhancedLocation\.horizontalAccuracy\.toDouble\(\)",
]
for pattern in nullable_misuses:
    if re.search(pattern, native, flags=re.MULTILINE):
        raise SystemExit(f"Uso anulável inseguro detectado: {pattern}")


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
validate_delimiters(runner, "run_hotfix_10_40_24_mapbox_common_location.ps1")

try:
    import yaml  # type: ignore
except ImportError:
    yaml = None
if yaml is not None:
    parsed = yaml.safe_load(pubspec)
    if parsed.get("version") != "1.0.37+53":
        raise SystemExit("Versão YAML divergente")

raw = MODEL.read_bytes()
if len(raw) < 12 or raw[:4] != b"glTF":
    raise SystemExit("Modelo 3D do Live Nav. não foi preservado")

print(
    f"Hotfix 10.40.24 validado: {len(checks)} verificações de compatibilidade "
    "Mapbox Common Location, Live Nav. e reroute preservados."
)
