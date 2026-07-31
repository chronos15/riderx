from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
map_file = root / 'apps/driver_app/lib/widgets/mapbox_app_map_view.dart'
pubspec = root / 'apps/driver_app/pubspec.yaml'
legacy_asset = root / 'apps/driver_app/assets/vehicles/navigation_arrow.png'

errors: list[str] = []

if not map_file.exists():
    errors.append(f'Arquivo ausente: {map_file}')
else:
    source = map_file.read_text(encoding='utf-8')
    required = [
        'map.location.updateSettings',
        'mb.DefaultLocationPuck2D(',
        'mb.PuckBearing.COURSE',
        'topImage: Uint8List.fromList(const <int>[])',
        'shadowImage: Uint8List.fromList(const <int>[])',
        'if (widget.useNavigationStyle)',
        "customData: const {'role': 'driver_vehicle'}",
    ]
    for token in required:
        if token not in source:
            errors.append(f'Trecho obrigatório ausente: {token}')

    forbidden = [
        'navigation_arrow.png',
        "customData: const {'role': 'navigation_arrow'}",
        '_navigationArrowImage',
    ]
    for token in forbidden:
        if token in source:
            errors.append(f'Trecho legado ainda presente: {token}')

if legacy_asset.exists():
    errors.append(f'Asset legado ainda existe: {legacy_asset}')

if not pubspec.exists() or 'version: 1.0.24+40' not in pubspec.read_text(encoding='utf-8'):
    errors.append('Versão esperada 1.0.24+40 não encontrada.')

if errors:
    print('Hotfix 10.40.8 inválido:')
    for error in errors:
        print(f' - {error}')
    sys.exit(1)

print('Hotfix 10.40.8 validado: puck oficial do Mapbox, sem seta por asset.')
