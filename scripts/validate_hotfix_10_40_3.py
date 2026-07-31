from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
driver = root / 'apps' / 'driver_app'
build_gradle = driver / 'android/app/build.gradle.kts'
pubspec = driver / 'pubspec.yaml'
kotlin_root = driver / 'android/app/src/main/kotlin'

build_text = build_gradle.read_text(encoding='utf-8')

for invalid in (
    'java.exclude("com/example/uber_driver_app/**")',
    'java.exclude("io/ridex/uber_driver_app/**")',
    'java.exclude("com/insiders/ridexdriver/**")',
    'sourceSets {',
):
    if invalid in build_text:
        raise SystemExit(f'Gradle ainda contem bloco invalido: {invalid}')

required_patterns = (
    r'legacyDriverActivityDirectories\s*=\s*listOf',
    r'legacyDirectory\.deleteRecursively\(\)',
    r'src/main/kotlin/com/example/uber_driver_app',
    r'src/main/kotlin/io/ridex/uber_driver_app',
    r'src/main/kotlin/com/insiders/ridexdriver',
)
for pattern in required_patterns:
    if not re.search(pattern, build_text):
        raise SystemExit(f'Protecao ausente no build.gradle.kts: {pattern}')

if not re.search(r'version:\s*1\.0\.19\+35', pubspec.read_text(encoding='utf-8')):
    raise SystemExit('Versao do motorista nao e 1.0.19+35.')

main_activities = list(kotlin_root.rglob('MainActivity.kt'))
expected = kotlin_root / 'com/insiders/riderxdriver/MainActivity.kt'
if main_activities != [expected]:
    raise SystemExit(f'MainActivity duplicada no pacote completo: {main_activities}')

print('Hotfix 10.40.3 validado estruturalmente.')
