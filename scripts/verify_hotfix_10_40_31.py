from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "apps/driver_app"
NATIVE_DIR = APP / "android/app/src/main/kotlin/com/insiders/riderxdriver"
EMBEDDED = NATIVE_DIR / "RiderXEmbeddedFreeDriveMap.kt"
RENDERER = NATIVE_DIR / "RiderXOfficialRouteRenderer.kt"
NAV_ACTIVITY = NATIVE_DIR / "RiderXNavigationActivity.kt"
FREE_ACTIVITY = NATIVE_DIR / "RiderXFreeDriveActivity.kt"
CONTROLLER = APP / "lib/controllers/driver_controller.dart"
GRADLE = APP / "android/app/build.gradle.kts"
REPORT = ROOT / "docs/HOTFIX_10_40_31_MAPBOX_OFFICIAL_FLOW_NO_TRAIL.md"

for path in (EMBEDDED, RENDERER, NAV_ACTIVITY, FREE_ACTIVITY, CONTROLLER, GRADLE, REPORT):
    if not path.is_file():
        raise SystemExit(f"Arquivo obrigatório ausente: {path.relative_to(ROOT)}")

embedded = EMBEDDED.read_text(encoding="utf-8")
renderer = RENDERER.read_text(encoding="utf-8")
nav_activity = NAV_ACTIVITY.read_text(encoding="utf-8")
free_activity = FREE_ACTIVITY.read_text(encoding="utf-8")
controller = CONTROLLER.read_text(encoding="utf-8")
gradle = GRADLE.read_text(encoding="utf-8")

checks = {
    "SDK 3.27.0 navigation": 'android-ndk27:3.27.0' in gradle,
    "SDK 3.27.0 ui-maps": 'ui-maps-ndk27:3.27.0' in gradle,
    "renderer oficial criado": "class RiderXOfficialRouteRenderer" in renderer,
    "route line API": "MapboxRouteLineApi(" in renderer,
    "route line view": "MapboxRouteLineView(" in renderer,
    "vanishing route line": ".vanishingRouteLineEnabled(true)" in renderer,
    "progress atualiza route line": "updateWithRouteProgress(routeProgress)" in renderer,
    "posição atualiza vanishing": "updateTraveledRouteLine(point)" in renderer,
    "rotas e alternativas oficiais": "setNavigationRoutes(routes, alternativesMetadata)" in renderer,
    "seleção de alternativa oficial": "findClosestRoute(" in renderer,
    "renderer ligado ao PlatformView": "RiderXOfficialRouteRenderer(" in embedded,
    "enhanced location direta": "location = enhancedLocation" in embedded,
    "key points diretos": "keyPoints = keyPoints" in embedded,
    "mesma localização no viewport": "viewportDataSource.onLocationChanged(enhancedLocation)" in embedded,
    "progress no viewport": "viewportDataSource.onRouteProgressChanged(routeProgress)" in embedded,
    "rota no viewport": "viewportDataSource.onRouteChanged(primary)" in embedded,
    "camera por NavigationCamera": "private val navigationCamera = NavigationCamera(" in embedded,
    "recentrar manual": '"recenter" ->' in embedded and "cameraDetachedByGesture = false" in embedded,
    "gesto suspende following": "navigationCamera.requestNavigationCameraToIdle()" in embedded,
    "SDK reroute habilitado": "navigation.setRerouteEnabled(true)" in embedded,
    "off-route somente observado": '"source" to "mapbox_sdk"' in embedded,
    "telemetria após changePosition": embedded.index("navigationLocationProvider.changePosition(") < embedded.index("emitThrottledNativeTelemetry("),
    "telemetria mapbox enhanced": '"source" to "mapbox_enhanced"' in embedded,
    "telemetria agrupada": '"nativeNavigationTelemetry"' in embedded,
    "fila latest wins Flutter": "_queuedLocation" in controller and "_queueLocationForUpload" in controller,
    "estado explícito de fallback": "enum _NativeLocationPipelineState" in controller,
    "fallback com suspeita e confirmação": "nativeSuspectedStall" in controller and "fallbackStarting" in controller,
    "recuperação cancela Geolocator": "nativeRecovering" in controller and "_cancelGeolocatorPipeline();" in controller,
    "active guidance bloqueia tracker concorrente": "if (!_nativeGuidanceActive || _nativeTelemetryFallbackActive)" in controller,
    "métrica idade enhanced": "enhancedAgeAvgMs" in embedded,
    "métrica changePosition": "changePositionAvgMs" in embedded,
    "métrica viewport": "viewportAvgMs" in embedded,
    "métrica route line": "routeLineAvgMs" in embedded,
    "métrica frames": "frames16=" in embedded and "frames33=" in embedded and "frames50=" in embedded,
    "métrica memória": "memoryMb=" in embedded,
    "métrica uploads Flutter": "uploadsSent=" in controller,
    "Activity sem transição de puck": "latLngTransitionOptions" not in nav_activity and "bearingTransitionOptions" not in nav_activity,
    "Free Drive sem transição de puck": "latLngTransitionOptions" not in free_activity and "bearingTransitionOptions" not in free_activity,
    "Activity com vanishing": ".vanishingRouteLineEnabled(true)" in nav_activity,
    "Activity registra indicador": "addOnIndicatorPositionChangedListener(routeLinePositionChangedListener)" in nav_activity,
    "Activity remove indicador": "removeOnIndicatorPositionChangedListener" in nav_activity,
    "rastro removido": "traveledTrailPoints" not in embedded and "traveledTrailRenderChunks" not in embedded,
    "sem prediction normal": "scheduleSafeVisualPrediction" not in embedded and "predictionRunnable" not in embedded,
    "sem displayLocation paralela": "var displayLocation" not in embedded,
    "sem filtro bearing nativo adicional": "filteredVisualBearing" not in embedded,
    "sem duração baseada em fix": "transitionBudget" not in embedded and "expectedEnhancedIntervalMillis" not in embedded,
    "sem watchdog de corredor": "monitorRouteCorridor" not in embedded and "routeCorridorMissStartedAtMillis" not in embedded,
    "sem reroute forçado no off-route": "forceNativeReroute" not in embedded,
    "lifecycle unregister observers": embedded.count("unregister") >= 4,
    "renderer cancelado no dispose": "officialRouteRenderer.cancel()" in embedded,
    "style reload religa route line": "officialRouteRenderer.bindStyle(style" in embedded,
    "fallback manual não é principal": "Nunca é o renderer principal" in embedded,
}

failed = [name for name, passed in checks.items() if not passed]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))

for forbidden in (
    "scheduleSafeVisualPrediction",
    "predictionHorizon",
    "lastPredictedLocation",
    "filteredVisualBearing",
    "expectedEnhancedIntervalMillis",
    "transitionBudget",
    "monitorRouteCorridor",
    "traveledTrailPoints",
    "traveledTrailRenderChunks",
):
    if forbidden in embedded:
        raise SystemExit(f"Código proibido reapareceu no fluxo normal: {forbidden}")


def validate_delimiters(source: str, label: str) -> None:
    stack: list[tuple[str, int]] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    state = "code"
    quote = ""
    triple = False
    i = 0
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
                triple = source[i : i + 3] == ch * 3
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
                if source[i : i + 3] == quote * 3:
                    state = "code"
                    i += 3
                    continue
            elif ch == quote:
                state = "code"
        i += 1
    if state not in ("code", "line"):
        raise SystemExit(f"Comentário/string não encerrado em {label}: {state}")
    if stack:
        raise SystemExit(f"Delimitadores não fechados em {label}: {stack[-5:]}")


for path in (EMBEDDED, RENDERER, NAV_ACTIVITY, FREE_ACTIVITY, CONTROLLER):
    validate_delimiters(path.read_text(encoding="utf-8"), path.name)

print(f"Hotfix 10.40.31 validado: {len(checks)} verificações estruturais aprovadas.")
