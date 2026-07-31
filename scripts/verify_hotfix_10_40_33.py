from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

PATHS = {
    "app": ROOT / "apps/driver_app/lib/app.dart",
    "controller": ROOT / "apps/driver_app/lib/controllers/driver_controller.dart",
    "location": ROOT / "apps/driver_app/lib/services/location_service.dart",
    "notifications": ROOT / "apps/driver_app/lib/services/notification_service.dart",
    "main_activity": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/MainActivity.kt",
    "free_drive": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt",
    "offer_notification": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXRideOfferNotification.kt",
    "embedded_map": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    "route_renderer": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXOfficialRouteRenderer.kt",
    "pubspec": ROOT / "apps/driver_app/pubspec.yaml",
    "report": ROOT / "docs/HOTFIX_10_40_33_DRIVER_GPS_FREE_DRIVE_CAMERA_PUCK.md",
    "manifest": ROOT / "MANIFEST_HOTFIX_10_40_33.txt",
    "marker": ROOT / "HOTFIX_10_40_33_APPLIED.txt",
}

for label, path in PATHS.items():
    if not path.is_file():
        raise SystemExit(f"Arquivo obrigatório ausente ({label}): {path.relative_to(ROOT)}")

text = {label: path.read_text(encoding="utf-8") for label, path in PATHS.items()}

checks = {
    "app observa ciclo de vida": "with WidgetsBindingObserver" in text["app"],
    "app observa status do serviço": "Geolocator.getServiceStatusStream()" in text["app"],
    "app verifica serviço": "Geolocator.isLocationServiceEnabled()" in text["app"],
    "app verifica permissão": "Geolocator.checkPermission()" in text["app"],
    "app pede permissão": "Geolocator.requestPermission()" in text["app"],
    "app abre configuração de localização": "Geolocator.openLocationSettings()" in text["app"],
    "app abre configuração de permissão": "Geolocator.openAppSettings()" in text["app"],
    "app bloqueia antes da Home": "if (!_locationRequirementSatisfied)" in text["app"] and "_DriverLocationRequiredPage" in text["app"],
    "tela não dispensável": "PopScope(" in text["app"] and "canPop: false" in text["app"],
    "payload fica pendente sem GPS": "_pendingNotificationData = Map<String, dynamic>.from(data)" in text["app"],
    "validação antes de online": ".ensureLocationAccess()" in text["controller"] and "Barreira obrigatória" in text["controller"],
    "serviço rejeita GPS desligado": "Ative a localização do dispositivo antes de ficar online" in text["location"],
    "Realtime encaminha ao Free Drive": "showRideOfferInFreeDrive" in text["notifications"],
    "Realtime envia offer id": "'ride_offer_id': offerId" in text["notifications"],
    "Realtime envia endereços": "'pickup_address'" in text["notifications"] and "'destination_address'" in text["notifications"],
    "controller dispara ponte uma vez por oferta": "NotificationService.instance.showRideOfferInFreeDrive(nextOffer!)" in text["controller"],
    "MainActivity recebe ponte": '"showOfferInFreeDrive"' in text["main_activity"],
    "broadcast restrito ao pacote": "setPackage(context.packageName)" in text["offer_notification"],
    "FCM encaminha ao Free Drive": "showInForegroundFreeDrive(context, data)" in text["offer_notification"],
    "ação de broadcast definida": "ACTION_FREE_DRIVE_RIDE_OFFER" in text["offer_notification"],
    "Free Drive registra receiver": "registerReceiver(rideOfferReceiver" in text["free_drive"],
    "Free Drive remove receiver": "unregisterReceiver(rideOfferReceiver)" in text["free_drive"],
    "Free Drive mostra chamada": "showRideOfferOverFreeDrive" in text["free_drive"],
    "Free Drive oferece recusar": '.setNegativeButton("Recusar")' in text["free_drive"],
    "Free Drive oferece ver rota": '.setNeutralButton("Ver rota")' in text["free_drive"],
    "Free Drive oferece aceitar": '.setPositiveButton("Aceitar")' in text["free_drive"],
    "Free Drive evita oferta duplicada": "visibleRideOfferId == offerId" in text["free_drive"],
    "Free Drive entrega ação ao Flutter": "forwardRideOfferToFlutter" in text["free_drive"] and "EXTRA_ACTION" in text["free_drive"],
    "Free Drive verifica LocationManager": "LocationManager" in text["free_drive"] and "isLocationServiceEnabled" in text["free_drive"],
    "Free Drive interrompe TripSession": "mapboxNavigation.stopTripSession()" in text["free_drive"],
    "Free Drive bloqueia diálogo": '.setCancelable(false)' in text["free_drive"],
    "Free Drive abre painel GPS": "Settings.ACTION_LOCATION_SOURCE_SETTINGS" in text["free_drive"],
    "Free Drive revalida no resume": "override fun onResume()" in text["free_drive"] and "ensureLocationServicesOrBlock()" in text["free_drive"],
    "estado da câmera monitorado": "navigationCameraState = state" in text["embedded_map"],
    "recuperação da câmera existe": "private fun ensureFollowingCamera()" in text["embedded_map"],
    "recuperação respeita gesto": "!followVehicle || cameraDetachedByGesture" in text["embedded_map"],
    "recuperação após progresso": "viewportDataSource.onRouteProgressChanged(routeProgress)" in text["embedded_map"] and "ensureFollowingCamera()" in text["embedded_map"],
    "recuperação sem animação longa": "applyCameraMode(animate = false)" in text["embedded_map"],
    "RouteLine ancora no puck": ".routeLineBelowLayerId(LocationComponentConstants.LOCATION_INDICATOR_LAYER)" in text["route_renderer"],
    "RouteLine reforça ordem": "keepRouteLayersBelowPuck(style)" in text["route_renderer"],
    "RouteLine move camadas": "moveStyleLayer" in text["route_renderer"] and "LayerPosition(null, puckLayerId, null)" in text["route_renderer"],
    "sem atualização de ordem por frame": "updateWithRouteProgress(routeProgress)" in text["route_renderer"] and text["route_renderer"].count("keepRouteLayersBelowPuck(style)") == 2,
    "versão atualizada": "version: 1.0.40+56" in text["pubspec"],
    "documentação sem migration": "Não há deploy de Supabase" in text["report"],
    "rastro não reintroduzido": "traveledTrailPoints" not in text["embedded_map"],
}

failed = [name for name, passed in checks.items() if not passed]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))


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
                state = "line"; i += 2; continue
            if ch == "/" and nxt == "*":
                state = "block"; i += 2; continue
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
            if ch == "\n": state = "code"
        elif state == "block":
            if ch == "*" and nxt == "/": state = "code"; i += 2; continue
        elif state == "string":
            if ch == "\\": i += 2; continue
            if triple:
                if source[i:i + 3] == quote * 3: state = "code"; i += 3; continue
            elif ch == quote:
                state = "code"
        i += 1
    if state not in ("code", "line"):
        raise SystemExit(f"Comentário/string não encerrado em {label}: {state}")
    if stack:
        raise SystemExit(f"Delimitadores não fechados em {label}: {stack[-5:]}")

for label in (
    "app", "controller", "location", "notifications", "main_activity",
    "free_drive", "offer_notification", "embedded_map", "route_renderer",
):
    validate_delimiters(text[label], label)

print(f"Hotfix 10.40.33 validado: {len(checks)} verificações estruturais aprovadas.")
