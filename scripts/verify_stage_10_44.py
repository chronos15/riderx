#!/usr/bin/env python3
from __future__ import annotations
import argparse
import hashlib
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--enforce-preserved', action='store_true')
parser.add_argument('--report', default='artifacts/navigation_stability/VALIDATION_RESULT.json')
args = parser.parse_args()

if args.enforce_preserved and (ROOT / 'ETAPA_10_45_APPLIED.txt').is_file():
    delegated = subprocess.run(
        [sys.executable, str(ROOT / 'scripts/verify_stage_10_45.py'), '--enforce-preserved'],
        cwd=ROOT,
    )
    raise SystemExit(delegated.returncode)
oks: list[tuple[str, str]] = []
warnings: list[tuple[str, str]] = []
failures: list[tuple[str, str]] = []

def check(label: str, condition: bool, detail: str = '') -> None:
    (oks if condition else failures).append((label, detail))

def warn(label: str, detail: str = '') -> None:
    warnings.append((label, detail))

def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding='utf-8', errors='ignore')

required = [
    'apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXPostRerouteCameraGuard.kt',
    'apps/driver_app/android/app/src/test/kotlin/com/insiders/riderxdriver/RiderXPostRerouteCameraGuardTest.kt',
    'apps/client_app/android/app/src/test/kotlin/com/insiders/riderx/RiderXClientDriverMotionSmootherTest.kt',
    'scripts/run_navigation_stability_10_44.ps1',
    'scripts/run_navigation_stability_10_44.sh',
    'scripts/verify_stage_10_44.py',
    '.github/workflows/riderx-navigation-stability.yml',
    'artifacts/navigation_stability/STAGE_10_44_PRESERVED_FILES.sha256',
    'README_ETAPA_10_44_NAVEGACAO_ESTAVEL.md',
    'README_APLICAR_PACOTE_SIMPLIFICADO_10_44.md',
    'README_PROJETO_COMPLETO_10_44.md',
    'CHECKLIST_ETAPA_10_44.md',
    'ETAPA_10_44_APPLIED.txt',
]
for rel in required:
    check(f'arquivo obrigatório: {rel}', (ROOT / rel).is_file())

driver = read('apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt')
guard = read('apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXPostRerouteCameraGuard.kt')
client_native = read('apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientDriverMotionSmoother.kt')
client_dart = read('apps/client_app/lib/controllers/ride_controller.dart')
client_gradle = read('apps/client_app/android/app/build.gradle.kts')
driver_gradle = read('apps/driver_app/android/app/build.gradle.kts')

check('guard atua somente após reroute', 'if (rerouted) {\n            armPostRerouteCameraRecovery()' in driver)
check('guard mantém NavigationCamera existente', 'NavigationCamera(' in driver and 'applyCameraMode' in driver)
check('guard verifica FOLLOWING antes de recuperar', 'NavigationCameraState.FOLLOWING' in driver and 'TRANSITION_TO_FOLLOWING' in driver)
check('gesto manual cancela recuperação', 'onMoveBegin' in driver and 'postRerouteCameraGuard.cancel()' in driver)
check('overview cancela recuperação', '"overview" ->' in driver and 'postRerouteCameraGuard.cancel()' in driver)
check('dispose cancela callbacks', 'disposed = true\n        postRerouteCameraGuard.cancel()' in driver)
check('guard invalida callbacks antigos por geração', 'currentGeneration != generation' in guard)
check('cliente Dart descarta timestamp igual ou antigo', '!effectiveAt.isAfter(_lastRawDriverAt!)' in client_dart)
check('cliente nativo descarta timestamp igual ou antigo', 'target.sourceTimestampMs <= previousSourceTimestampMs' in client_native)
check('cliente permite rebase somente após interrupção longa', 'SOURCE_CLOCK_REBASE_AFTER_MS' in client_native and 'SOURCE_CLOCK_REBASE_MIN_BACKWARD_MS' in client_native)
check('JUnit somente em teste do Cliente', 'testImplementation("junit:junit:4.13.2")' in client_gradle)
check('JUnit somente em teste do Motorista', 'testImplementation("junit:junit:4.13.2")' in driver_gradle)
check('Cliente versionado 1.0.44+47', 'version: 1.0.44+47' in read('apps/client_app/pubspec.yaml'))
check('Motorista preserva 10.44 ou evolui para 10.45', any(v in read('apps/driver_app/pubspec.yaml') for v in ['version: 1.0.44+59','version: 1.0.45+60']))

navigation_workflow = read('.github/workflows/riderx-navigation-stability.yml')
release_workflow = read('.github/workflows/riderx-release-candidate.yml')
regression_workflow = read('.github/workflows/riderx-regression.yml')
shell_runner = read('scripts/run_navigation_stability_10_44.sh')
release_gate = read('scripts/verify_release_candidate_10_42.py')
regression_gate = read('scripts/verify_stage_10_43.py')
check('workflow 10.44 fixa Node 22.16.0', "node-version: '22.16.0'" in navigation_workflow)
check('runner Linux executa somente contratos anteriores', 'node --test --test-reporter=spec' in shell_runner and 'run_regression_10_43.sh contracts' not in shell_runner)
check('Release Gate usa preservação 10.44', 'verify_stage_10_44.py --enforce-preserved' in release_workflow)
check('Regression Gate usa preservação 10.44', 'verify_stage_10_44.py --enforce-preserved' in regression_workflow)
check('verificador 10.42 delega baseline para 10.44', "verify_stage_10_44.py'), '--enforce-preserved'" in release_gate)
check('verificador 10.43 delega baseline para 10.44', "verify_stage_10_44.py'), '--enforce-preserved'" in regression_gate)

manifest = ROOT / 'artifacts/navigation_stability/STAGE_10_44_PRESERVED_FILES.sha256'
if args.enforce_preserved:
    missing: list[str] = []
    changed: list[str] = []
    for line in manifest.read_text(encoding='utf-8').splitlines() if manifest.is_file() else []:
        if not line.strip():
            continue
        expected, rel = line.split('  ', 1)
        target = ROOT / rel
        if not target.is_file():
            missing.append(rel)
        elif hashlib.sha256(target.read_bytes()).hexdigest() != expected:
            changed.append(rel)
    check('arquivos fora do escopo preservados', not missing and not changed,
          f'ausentes={missing[:5]} alterados={changed[:5]}')
else:
    warn('manifesto de preservação não aplicado', 'use --enforce-preserved')

contract_files = sorted((ROOT / 'tests/regression/contracts').glob('*.test.mjs'))
contracts = subprocess.run(
    ['node', '--test', '--test-reporter=spec', *[str(path) for path in contract_files]],
    cwd=ROOT,
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)
check('contratos da Etapa 10.43 continuam aprovados',
      contracts.returncode == 0 and 'fail 0' in contracts.stdout,
      contracts.stdout[-1600:])
check('runner da Etapa 10.43 continua presente',
      (ROOT / 'scripts/run_regression_10_43.ps1').is_file() and
      (ROOT / 'scripts/run_regression_10_43.sh').is_file())

report = {
    'stage': '10.44',
    'generatedAt': datetime.now(timezone.utc).isoformat(),
    'preservedEnforced': args.enforce_preserved,
    'ok': [label for label, _ in oks],
    'warnings': [{'label': label, 'detail': detail} for label, detail in warnings],
    'failures': [{'label': label, 'detail': detail} for label, detail in failures],
}
report_path = ROOT / args.report
report_path.parent.mkdir(parents=True, exist_ok=True)
report_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')

for index, (label, _) in enumerate(oks, 1):
    print(f'[OK] {index:02d} - {label}')
for label, detail in warnings:
    print(f'[WARN] {label}' + (f' — {detail}' if detail else ''))
for label, detail in failures:
    print(f'[FAIL] {label}' + (f' — {detail}' if detail else ''))
print(f'\nResultado: {len(oks)} aprovadas, {len(warnings)} avisos, {len(failures)} falhas.')
raise SystemExit(1 if failures else 0)
