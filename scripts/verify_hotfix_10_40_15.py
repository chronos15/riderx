from __future__ import annotations

import sys
from pathlib import Path


def require(path: Path, *needles: str) -> None:
    if not path.is_file():
        raise SystemExit(f"Arquivo ausente: {path}")
    text = path.read_text(encoding="utf-8")
    for needle in needles:
        if needle not in text:
            raise SystemExit(f"Conteúdo ausente em {path}: {needle}")


def main() -> None:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    app = root / "apps" / "client_app"
    kotlin = app / "android" / "app" / "src" / "main" / "kotlin" / "com" / "insiders" / "riderx"

    require(
        app / "lib" / "widgets" / "native_driver_tracking_map.dart",
        "class NativeDriverTrackingMapController",
        "class NativeDriverTrackingMap",
        "automaticRecentering': false",
        "client_driver_tracking_map",
        "void didChangeDependencies()",
    )
    require(
        app / "lib" / "views" / "home" / "client_home_page.dart",
        "NativeDriverTrackingMap(",
        "_driverTrackingMapController.recenter()",
        "_clientRideMap3D",
        "followVehicle: false",
    )
    require(
        app / "lib" / "controllers" / "ride_controller.dart",
        "['accepted', 'driver_arriving', 'driver_arrived', 'in_progress']",
        "bool get shouldTrackDriver",
    )
    require(
        app / "lib" / "utils" / "client_ride_navigation_policy.dart",
        "automaticRecenteringEnabled => false",
        "rideInProgress ? destination : pickup",
    )
    require(
        kotlin / "RiderXClientRideMap.kt",
        "NavigationLocationProvider()",
        "mapbox_navigation_puck_icon",
        "Deliberadamente não altera centro, zoom ou bearing",
        '"recenter"',
        ".bearing(0.0)",
        "if (is3D) 38.0 else 0.0",
    )
    require(
        kotlin / "MainActivity.kt",
        '"riderx/client_driver_tracking_map"',
        "RiderXClientRideMapFactory",
        "FlutterFragmentActivity",
    )
    require(
        app / "android" / "app" / "build.gradle.kts",
        'ndkVersion = "27.0.12077973"',
        'implementation("com.mapbox.navigationcore:ui-maps-ndk27:3.27.0")',
        'implementation("com.mapbox.navigationcore:ui-components-ndk27:3.27.0")',
    )
    require(
        app / "android" / "settings.gradle.kts",
        "https://api.mapbox.com/downloads/v2/releases/maven",
        "MAPBOX_DOWNLOADS_TOKEN",
    )
    require(app / "pubspec.yaml", "version: 1.0.26+41")
    require(
        app / "test" / "client_ride_navigation_policy_test.dart",
        "a câmera nunca recentraliza automaticamente",
    )

    # O widget antigo ainda existe para planejamento/fallback, mas a tela ativa
    # não pode ativar follow automático durante uma corrida.
    home = (app / "lib" / "views" / "home" / "client_home_page.dart").read_text(encoding="utf-8")
    if "followVehicle: liveTracking" in home:
        raise SystemExit("Acompanhamento Flutter automático ainda está ativo no Cliente.")

    print("Hotfix 10.40.15 validado: TOP view nativo, puck oficial e câmera manual.")


if __name__ == "__main__":
    main()
