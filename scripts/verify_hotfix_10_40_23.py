from __future__ import annotations

from pathlib import Path
import json
import re
import struct

ROOT = Path(__file__).resolve().parents[1]

FILES = {
    "native": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt",
    "options": ROOT / "apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationOptions.kt",
    "controller": ROOT / "apps/driver_app/lib/controllers/driver_controller.dart",
    "page": ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart",
    "preference": ROOT / "apps/driver_app/lib/services/navigation_preference_service.dart",
    "app_map": ROOT / "apps/driver_app/lib/widgets/app_map_view.dart",
    "native_widget": ROOT / "apps/driver_app/lib/widgets/native_free_drive_navigation_map.dart",
    "pubspec": ROOT / "apps/driver_app/pubspec.yaml",
    "model": ROOT / "apps/driver_app/android/app/src/main/assets/riderx_navigation_car.glb",
    "readme": ROOT / "README_HOTFIX_ETAPA_10_40_23_LIVE_NAV.md",
    "runner": ROOT / "scripts/run_hotfix_10_40_23_live_nav.ps1",
    "manifest": ROOT / "MANIFEST_HOTFIX_10_40_23.txt",
}

for label, path in FILES.items():
    if not path.is_file():
        raise SystemExit(f"Arquivo ausente ({label}): {path.relative_to(ROOT)}")

text = {
    label: path.read_text(encoding="utf-8")
    for label, path in FILES.items()
    if label != "model"
}

checks = {
    "versão motorista 1.0.36+52": "version: 1.0.36+52" in text["pubspec"],
    "shared_preferences declarado": "shared_preferences: 2.5.3" in text["pubspec"],
    "chave persistente Live Nav": "driver_live_navigation_enabled" in text["preference"],
    "leitura da preferência": "Future<bool> loadLiveNavigation()" in text["preference"],
    "gravação da preferência": "Future<void> saveLiveNavigation(bool enabled)" in text["preference"],
    "estado Live Nav na tela": "bool _liveNavigationEnabled = false;" in text["page"],
    "preferência carregada no init": "unawaited(_loadLiveNavigationPreference());" in text["page"],
    "ativação força 3D padrão": "if (enabled) _navigation3D = true;" in text["page"],
    "botão LIVE no mapa": "label: 'LIVE'" in text["page"],
    "botão LIVE possui estado ativo": "active: liveNavigation" in text["page"],
    "callback de toggle conectado": "onToggleLiveNavigation: _toggleLiveNavigation" in text["page"],
    "AppMap recebe Live Nav": "final bool liveNavigation;" in text["app_map"] and "liveNavigation: liveNavigation" in text["app_map"],
    "widget nativo recebe Live Nav": "final bool liveNavigation;" in text["native_widget"] and "'liveNavigation': widget.liveNavigation" in text["native_widget"],
    "assinatura recria payload": "..write(widget.liveNavigation)" in text["native_widget"],
    "Mapbox Standard selecionado": "liveNavigation -> Style.STANDARD" in text["native"],
    "import basemap Standard": "STANDARD_BASEMAP_IMPORT_ID = \"basemap\"" in text["native"],
    "preset day/night": '"lightPreset"' in text["native"] and '"night"' in text["native"],
    "objetos 3D configuráveis": '"show3dObjects"' in text["native"] and "Value.valueOf(is3D)" in text["native"],
    "puck 3D Mapbox": "LocationPuck3D(" in text["native"],
    "modelo 3D local": 'modelUri = "asset://riderx_navigation_car.glb"' in text["native"],
    "escala de viewport": "modelScaleMode = ModelScaleMode.VIEWPORT" in text["native"],
    "sombras do puck 3D": "modelCastShadows = true" in text["native"] and "modelReceiveShadows = true" in text["native"],
    "puck oficial 2D preservado": "mapbox_navigation_puck_icon" in text["native"],
    "bearing por curso": "puckBearing = PuckBearing.COURSE" in text["native"],
    "pitch elevado Live Nav": "liveNavigation && navigationMode -> 67.0" in text["native"],
    "pitch TOP Live Nav": "liveNavigation -> 46.0" in text["native"],
    "câmera usa pitch centralizado": "followingPitchPropertyOverride(followingPitch())" in text["native"],
    "estilo recarrega no toggle": '(next["liveNavigation"] as? Boolean) != liveNavigation' in text["native"],
    "3D altera configuração Standard": "configureStandardStyle(it, forceDayFallback = false)" in text["native"],
    "reroute nativo preservado": "navigation.setRerouteEnabled(true)" in text["native"] and "navigation.requestRoutes(" in text["native"],
    "Active Guidance preservada": "navigation.setNavigationRoutes(routes)" in text["native"],
    "map matching local preservado": "navigationLocationProvider.changePosition(" in text["native"],
    "fixes fora de ordem descartados": "realtimeNanos <= lastPresentedRealtimeNanos" in text["native"],
    "executor de servidor separado": "Executors.newSingleThreadExecutor()" in text["native"],
    "RPC de rota preservado": "upsert_ride_navigation_route_rpc" in text["native"],
    "previsão do navegador preservada": ".navigatorPredictionMillis(700L)" in text["options"],
    "sensores preservados": ".enableSensors(true)" in text["options"],
    "cold start no runner": "adb shell am force-stop $PackageName" in text["runner"],
    "README descreve rollback pelo toggle": "Desligado" in text["readme"] and "estilos RiderX Light/Dark" in text["readme"],
}

failed = [label for label, ok in checks.items() if not ok]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))

# Valida o cabeçalho GLB 2.0 e os comprimentos declarados.
raw = FILES["model"].read_bytes()
if len(raw) < 20 or raw[:4] != b"glTF":
    raise SystemExit("Modelo 3D não é um GLB válido")
version, declared_length = struct.unpack_from("<II", raw, 4)
if version != 2:
    raise SystemExit(f"Versão GLB inesperada: {version}")
if declared_length != len(raw):
    raise SystemExit(
        f"Comprimento GLB divergente: declarado={declared_length}, real={len(raw)}"
    )
json_length, json_type = struct.unpack_from("<II", raw, 12)
if json_type != 0x4E4F534A:
    raise SystemExit("Primeiro chunk do GLB não é JSON")
json_start = 20
json_end = json_start + json_length
try:
    gltf = json.loads(raw[json_start:json_end].decode("utf-8").rstrip(" \t\r\n\x00"))
except Exception as exc:
    raise SystemExit(f"JSON interno do GLB inválido: {exc}") from exc
if gltf.get("asset", {}).get("version") != "2.0":
    raise SystemExit("Asset GLTF interno não declara versão 2.0")
if not gltf.get("meshes") or not gltf.get("nodes"):
    raise SystemExit("Modelo 3D não contém meshes/nodes")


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
                    raise SystemExit(
                        f"Delimitador inválido em {label}: {ch} na posição {i}"
                    )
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
        recent = ", ".join(f"{char}@{pos}" for char, pos in stack[-10:])
        raise SystemExit(f"Delimitadores não fechados em {label}: {recent}")


for label in ("native", "options", "controller", "page", "preference", "app_map", "native_widget"):
    validate_delimiters(text[label], label)

# Impede a regressão específica que já ocorreu no PlatformView: dois dispose
# dentro do mesmo State do mapa nativo. A página principal possui vários States
# legítimos e, por isso, não é validada por contagem global.
if text["native_widget"].count("void dispose()") != 1:
    raise SystemExit("O State do mapa nativo deve conter exatamente um void dispose()")

try:
    import yaml  # type: ignore
except ImportError:
    yaml = None
if yaml is not None:
    parsed = yaml.safe_load(text["pubspec"])
    if parsed.get("version") != "1.0.36+52":
        raise SystemExit("Versão YAML divergente")
    if parsed.get("dependencies", {}).get("shared_preferences") != "2.5.3":
        raise SystemExit("shared_preferences divergente no YAML")

print(
    f"Hotfix 10.40.23 validado: {len(checks)} verificações de Live Nav., "
    f"GLB 2.0 e preservação da navegação nativa."
)
