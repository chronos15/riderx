from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
driver = root / 'apps' / 'driver_app'
kotlin = driver / 'android' / 'app' / 'src' / 'main' / 'kotlin'

checks = {
    driver / 'pubspec.yaml': r'version:\s*1\.0\.18\+34',
    kotlin / 'com/insiders/riderxdriver/MainActivity.kt': r'RIDE_OFFER_NOTIFICATION_CHANNEL',
    kotlin / 'com/insiders/riderxdriver/RiderXFirebaseMessagingService.kt': r'RiderXRideOfferNotification\.show',
    kotlin / 'com/insiders/riderxdriver/RiderXRideOfferNotification.kt': r'addAction\(0, "Aceitar"',
    driver / 'lib/services/notification_service.dart': r'cancelOfferNotification',
    driver / 'lib/controllers/driver_controller.dart': r'handleRideOfferNotification',
    root / 'supabase/functions/_shared/push.ts': r"message\.eventType === 'ride_offer_created'",
    root / 'supabase/functions/request_ride/index.ts': r'visible_duration_seconds',
}

for path, pattern in checks.items():
    if not path.is_file():
        raise SystemExit(f'Arquivo ausente: {path}')
    if not re.search(pattern, path.read_text(encoding='utf-8')):
        raise SystemExit(f'Padrao ausente em {path}: {pattern}')

manifest = driver / 'android/app/src/main/AndroidManifest.xml'
ET.parse(manifest)
manifest_text = manifest.read_text(encoding='utf-8')
if 'USE_FULL_SCREEN_INTENT' in manifest_text:
    raise SystemExit('Permissao full-screen intent nao deve ser usada.')

main_activities = list(kotlin.rglob('MainActivity.kt'))
expected = kotlin / 'com/insiders/riderxdriver/MainActivity.kt'
if main_activities != [expected]:
    raise SystemExit(f'MainActivity duplicada: {main_activities}')

print('Hotfix 10.40.2 validado estruturalmente.')
