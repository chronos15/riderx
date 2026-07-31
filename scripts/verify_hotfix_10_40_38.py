#!/usr/bin/env python3
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
controller = (ROOT / 'apps/client_app/lib/controllers/ride_controller.dart').read_text(encoding='utf-8')
home = (ROOT / 'apps/client_app/lib/views/home/client_home_page.dart').read_text(encoding='utf-8')
checks = []

def check(label, condition):
    checks.append((label, bool(condition)))

required = [
    'loadCategoryOptions',
    'clearCategoryOptions',
    'loadOperationConfig',
    '_applyOperationConfig',
    '_configInt',
    '_configNum',
    '_ensureFareSubscription',
    '_scheduleFareOptionsReload',
]
for name in required:
    check(f'{name} defined once', len(re.findall(r'(?m)^  (?:Future<[^>]+>|void|int|num)\s+' + re.escape(name) + r'\s*\(', controller)) == 1)

check('category loader calls rideOptions', 'final result = await _service.rideOptions(' in controller)
check('operation config calls backend', 'final config = await _service.operationConfig(' in controller)
check('fare realtime subscription restored', '_service.subscribeFareChanges(' in controller)
check('fare reload remains debounced', 'Timer(const Duration(milliseconds: 350)' in controller)
check('active sheet callback is not const', 'child: const FractionallySizedBox(' not in home)
check('active sheet still receives new ride callback', '_ActiveRideDetailsSheet(onNewRide: _startNewRide)' in home)

# Confirm the previous hotfix remains structurally intact.
previous = subprocess.run(
    [sys.executable, str(ROOT / 'scripts/verify_hotfix_10_40_37.py')],
    cwd=ROOT,
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)
check('Hotfix 10.40.37 regression verifier passes', previous.returncode == 0 and '74/74 checks passed' in previous.stdout)

failed = [label for label, ok in checks if not ok]
for index, (label, ok) in enumerate(checks, 1):
    print(f'[{"OK" if ok else "FAIL"}] {index:02d} - {label}')
print(f'\nResult: {len(checks)-len(failed)}/{len(checks)} checks passed.')
if failed:
    print(previous.stdout)
    sys.exit(1)
