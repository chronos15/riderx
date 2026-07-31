from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
gradle = (root / 'apps/driver_app/android/app/build.gradle.kts').read_text(encoding='utf-8')
service = (root / 'apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFirebaseMessagingService.kt').read_text(encoding='utf-8')
pubspec = (root / 'apps/driver_app/pubspec.yaml').read_text(encoding='utf-8')
manifest = (root / 'apps/driver_app/android/app/src/main/AndroidManifest.xml').read_text(encoding='utf-8')

checks = {
    'Firebase BoM declarado': 'com.google.firebase:firebase-bom:34.16.0' in gradle,
    'Firebase Messaging principal declarado': 'implementation("com.google.firebase:firebase-messaging")' in gradle,
    'Nenhum firebase-messaging-ktx': 'firebase-messaging-ktx' not in gradle,
    'RemoteMessage importado': 'com.google.firebase.messaging.RemoteMessage' in service,
    'Serviço FlutterFire estendido': 'FlutterFirebaseMessagingService()' in service,
    'Serviço registrado no Manifest': 'android:name=".RiderXFirebaseMessagingService"' in manifest,
    'Versão 1.0.20+36': 'version: 1.0.20+36' in pubspec,
}

failed = [name for name, ok in checks.items() if not ok]
for name, ok in checks.items():
    print(('OK  ' if ok else 'FAIL') + name)
if failed:
    sys.exit(1)
print('Hotfix 10.40.4 validado estaticamente.')
