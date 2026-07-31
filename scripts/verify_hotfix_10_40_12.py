from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]

checks = []

def contains(path: str, needle: str) -> None:
    text = (ROOT / path).read_text(encoding='utf-8')
    if needle not in text:
        raise AssertionError(f'{path}: conteúdo ausente: {needle}')
    checks.append(f'OK {path}: {needle}')

def not_contains(path: str, needle: str) -> None:
    text = (ROOT / path).read_text(encoding='utf-8')
    if needle in text:
        raise AssertionError(f'{path}: conteúdo proibido: {needle}')
    checks.append(f'OK {path}: sem {needle}')

def count(path: str, needle: str, expected: int) -> None:
    text = (ROOT / path).read_text(encoding='utf-8')
    actual = text.count(needle)
    if actual != expected:
        raise AssertionError(f'{path}: {needle!r} aparece {actual}x; esperado {expected}x')
    checks.append(f'OK {path}: {needle} = {expected}')

try:
    main = 'apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/MainActivity.kt'
    native = 'apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt'
    dart_native = 'apps/driver_app/lib/widgets/native_free_drive_navigation_map.dart'
    client_map = 'apps/client_app/lib/widgets/mapbox_app_map_view.dart'
    client_home = 'apps/client_app/lib/views/home/client_home_page.dart'

    contains(main, 'class MainActivity : FlutterFragmentActivity()')
    contains(native, 'mapView.setViewTreeLifecycleOwner(lifecycleOwner)')
    contains(native, 'private var buildings3DController: RiderXMap3DBuildingsController? = null')
    not_contains(native, 'private lateinit var buildings3DController')
    count(dart_native, 'void dispose()', 1)

    contains(native, 'Color.rgb(96, 58, 243)')
    contains(native, 'Color.rgb(163, 44, 230)')
    contains(native, 'Color.rgb(242, 112, 22)')
    contains(native, 'Color.rgb(255, 176, 32)')
    contains(native, 'createDestinationPinBitmap')
    contains(native, 'createPointAnnotationManager')

    contains(client_map, "mapbox://styles/mapbox/navigation-day-v1")
    contains(client_map, "mapbox://styles/mapbox/navigation-night-v1")
    contains(client_map, '0xFF603AF3')
    contains(client_map, '0xFFA32CE6')
    contains(client_map, '0xFFF27016')
    contains(client_map, '0xFFFFB020')
    contains(client_map, '_buildDestinationPin')
    contains(client_home, 'displayedRoute.length >= 2')

    contains('apps/driver_app/pubspec.yaml', 'version: 1.0.28+44')
    contains('apps/client_app/pubspec.yaml', 'version: 1.0.24+39')
except Exception as exc:
    print(f'FALHA: {exc}', file=sys.stderr)
    sys.exit(1)

print(f'Hotfix 10.40.12 validado: {len(checks)} verificações.')
for item in checks:
    print(item)
