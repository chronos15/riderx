from __future__ import annotations

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]

FILES = {
    "native": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    "options": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationOptions.kt",
    "controller": ROOT / "apps/driver_app/lib/controllers/driver_controller.dart",
    "location": ROOT / "apps/driver_app/lib/services/location_service.dart",
    "page": ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart",
    "app_map": ROOT / "apps/driver_app/lib/widgets/app_map_view.dart",
    "models": ROOT / "apps/driver_app/lib/widgets/map_models.dart",
    "native_widget": ROOT / "apps/driver_app/lib/widgets/native_free_drive_navigation_map.dart",
    "pubspec": ROOT / "apps/driver_app/pubspec.yaml",
    "readme": ROOT / "README_HOTFIX_ETAPA_10_40_22_REROUTE_NATIVO_FLUIDEZ.md",
    "runner": ROOT / "scripts/run_hotfix_10_40_22_native_reroute_realtime.ps1",
    "manifest": ROOT / "MANIFEST_HOTFIX_10_40_22.txt",
}

for label, path in FILES.items():
    if not path.is_file():
        raise SystemExit(f"Arquivo ausente ({label}): {path.relative_to(ROOT)}")

text = {label: path.read_text(encoding="utf-8") for label, path in FILES.items()}

checks = {
    "RoutesObserver importado": "import com.mapbox.navigation.core.directions.session.RoutesObserver" in text["native"],
    "RouteProgressObserver importado": "import com.mapbox.navigation.core.trip.session.RouteProgressObserver" in text["native"],
    "OffRouteObserver importado": "import com.mapbox.navigation.core.trip.session.OffRouteObserver" in text["native"],
    "RoutesObserver registrado": "navigation.registerRoutesObserver(routesObserver)" in text["native"],
    "RouteProgress registrado": "navigation.registerRouteProgressObserver(routeProgressObserver)" in text["native"],
    "OffRoute registrado": "navigation.registerOffRouteObserver(offRouteObserver)" in text["native"],
    "reroute SDK habilitado": "navigation.setRerouteEnabled(true)" in text["native"],
    "rota nativa solicitada": "navigation.requestRoutes(" in text["native"],
    "Active Guidance configurado": "navigation.setNavigationRoutes(routes)" in text["native"],
    "fallback de saída em 1,8 s": "}, 1_800L)" in text["native"],
    "retry nativo": "private fun scheduleNativeRouteRetry" in text["native"],
    "contingência Dart": 'channel.invokeMethod("nativeGuidanceState", false)' in text["native"],
    "troca de destino invalida callback": "nativeRouteRequestRevision += 1" in text["native"],
    "troca de destino libera request": "nativeRouteRequestInFlight = false" in text["native"],
    "polyline6 decodificada": "PolylineUtils.decode(geometry, 6)" in text["native"],
    "rota sincronizada em executor": "Executors.newSingleThreadExecutor()" in text["native"],
    "RPC existente preservado": "upsert_ride_navigation_route_rpc" in text["native"],
    "ponte reduzida a 240 pontos": "routePointsForFlutter(nativePrimaryPoints)" in text["native"] and "maxPoints: Int = 240" in text["native"],
    "fixes fora de ordem ignorados": "realtimeNanos <= lastPresentedRealtimeNanos" in text["native"],
    "transição dinâmica de posição": "coerceIn(240L, 390L)" in text["native"],
    "transição dinâmica de bearing": "coerceIn(220L, 360L)" in text["native"],
    "filtro de jitter parado": "speedMps < 0.75" in text["native"],
    "Mapbox mínimo 250 ms": ".minimumInterval(250L)" in text["options"],
    "Mapbox intervalo 400 ms": ".interval(400L)" in text["options"],
    "previsão 700 ms": ".navigatorPredictionMillis(700L)" in text["options"],
    "sensores habilitados": ".enableSensors(true)" in text["options"],
    "estado de guidance no controller": "bool _nativeGuidanceActive = false;" in text["controller"],
    "rota nativa adotada no Flutter": "void applyNativeNavigationRoute(" in text["controller"],
    "detector Dart suspenso": "if (_nativeGuidanceActive)" in text["controller"],
    "Edge Function não sobrescreve rota nativa": "if (_nativeGuidanceActive) return;" in text["controller"],
    "upload ativo 1 segundo": "const Duration(milliseconds: 1000)" in text["controller"],
    "Geolocator de negócio em 1 segundo": "navigation ? 1000 : 1800" in text["location"],
    "callback de rota conectado": "onNativeRouteUpdated:" in text["page"],
    "callback de guidance conectado": "onNativeGuidanceStateChanged:" in text["page"],
    "credenciais entregues ao executor nativo": "supabaseAccessToken:" in text["page"],
    "modelo de update nativo": "class NativeNavigationRouteUpdate" in text["models"],
    "evento nativo tratado": "case 'nativeRouteUpdated':" in text["native_widget"],
    "payload contém rideId": "'rideId': widget.rideId" in text["native_widget"],
    "AppMap repassa callbacks": "onNativeRouteUpdated: onNativeRouteUpdated" in text["app_map"],
    "versão motorista": "version: 1.0.35+51" in text["pubspec"],
    "cold start no runner": "adb shell am force-stop $PackageName" in text["runner"],
}

failed = [label for label, ok in checks.items() if not ok]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))

# Garante que a rota nativa realmente é registrada antes de ser tratada como guidance.
request_pos = text["native"].find("navigation.requestRoutes(")
set_routes_pos = text["native"].find("navigation.setNavigationRoutes(routes)", request_pos)
if request_pos < 0 or set_routes_pos < 0:
    raise SystemExit("Fluxo requestRoutes -> setNavigationRoutes incompleto")

# Não pode reintroduzir a rota Flutter enquanto o SDK nativo está ativo.
schedule_pos = text["controller"].find("void _scheduleActiveRouteRefresh")
schedule_end = text["controller"].find("Future<void> _refreshActiveRoute", schedule_pos)
if schedule_pos < 0 or schedule_end < 0:
    raise SystemExit("Bloco _scheduleActiveRouteRefresh não encontrado")
schedule_block = text["controller"][schedule_pos:schedule_end]
if "if (_nativeGuidanceActive) return;" not in schedule_block:
    raise SystemExit("_scheduleActiveRouteRefresh não protege a Active Guidance nativa")

# Detecta named arguments duplicados no updateLocation, regressão que impede build Dart.
for match in re.finditer(r"\.updateLocation\((.*?)\)\s*\.timeout", text["controller"], re.S):
    names = re.findall(r"^\s*([A-Za-z_]\w*)\s*:", match.group(1), re.M)
    duplicates = sorted({name for name in names if names.count(name) > 1})
    if duplicates:
        raise SystemExit(f"Named arguments duplicados em updateLocation: {duplicates}")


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


for label in ("native", "options", "controller", "location", "page", "app_map", "models", "native_widget"):
    validate_delimiters(text[label], label)

try:
    import yaml  # type: ignore
except ImportError:
    yaml = None
if yaml is not None:
    parsed = yaml.safe_load(text["pubspec"])
    if parsed.get("version") != "1.0.35+51":
        raise SystemExit("Versão YAML divergente")

print(f"Hotfix 10.40.22 validado: {len(checks)} verificações de reroute, fluidez e desacoplamento.")
