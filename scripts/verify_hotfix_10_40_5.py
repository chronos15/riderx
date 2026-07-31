from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
activity = ROOT / 'apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt'
portrait = ROOT / 'apps/driver_app/android/app/src/main/res/layout/activity_riderx_navigation.xml'
landscape = ROOT / 'apps/driver_app/android/app/src/main/res/layout-land/activity_riderx_navigation.xml'
drawable = ROOT / 'apps/driver_app/android/app/src/main/res/drawable/riderx_nav_control.xml'
pubspec = ROOT / 'apps/driver_app/pubspec.yaml'

checks = []

def require(condition: bool, message: str) -> None:
    checks.append((condition, message))

code = activity.read_text(encoding='utf-8')
require('10,0.95,14,1.08,18,1.24,22,1.38' in code, 'seta nativa reduzida')
require('10,4.2,14,6.0,18,9.0,22,11.5' in code, 'polyline principal reduzida')
require('10,6.5,14,9.0,18,13.0,22,16.0' in code, 'contorno principal reduzido')
require('19.65' in code and '19.45' in code and '17.20' in code, 'zoom nativo preservado')
require('PuckBearing.COURSE' in code, 'bearing nativo preservado')
require('findClosestRoute' in code, 'seleção de rota alternativa preservada')
require('requestNavigationCameraToOverview' in code, 'visão geral preservada')
require('voiceInstructionsPlayer.volume' in code, 'controle de voz preservado')
require('RiderXNavigationActivity' in code, 'navegação nativa preservada')

for xml_file in (portrait, landscape, drawable):
    try:
        ET.parse(xml_file)
        require(True, f'XML válido: {xml_file.relative_to(ROOT)}')
    except ET.ParseError as exc:
        require(False, f'XML inválido: {xml_file.relative_to(ROOT)}: {exc}')

for xml_file in (portrait, landscape):
    text = xml_file.read_text(encoding='utf-8')
    require('android:id="@+id/actionRail"' in text, f'trilho presente: {xml_file.name}')
    require('android:layout_width="58dp"' in text, f'controles 58dp: {xml_file.name}')
    for control in ('cameraModeButton', 'dimensionButton', 'soundButton', 'routeOverview', 'recenter'):
        require(f'android:id="@+id/{control}"' in text, f'{control} preservado em {xml_file.name}')

require('<corners android:radius="18dp" />' in drawable.read_text(encoding='utf-8'), 'cantos 18dp')
require('version: 1.0.21+37' in pubspec.read_text(encoding='utf-8'), 'versão 1.0.21+37')

failed = [message for ok, message in checks if not ok]
for ok, message in checks:
    print(f"[{'OK' if ok else 'ERRO'}] {message}")

if failed:
    print(f'\n{len(failed)} validação(ões) falharam.', file=sys.stderr)
    sys.exit(1)
print(f'\nHotfix 10.40.5 validado: {len(checks)} verificações.')
