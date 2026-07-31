#!/usr/bin/env python3
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT.parent / 'riderx_104039_baseline'

files = {
    'map_controller': ROOT / 'apps/client_app/lib/controllers/map_controller.dart',
    'ride_controller': ROOT / 'apps/client_app/lib/controllers/ride_controller.dart',
    'home': ROOT / 'apps/client_app/lib/views/home/client_home_page.dart',
    'route_change': ROOT / 'apps/client_app/lib/views/home/ride_route_change_page.dart',
    'history': ROOT / 'apps/client_app/lib/views/home/history_page.dart',
    'activity': ROOT / 'apps/client_app/lib/views/home/client_experience_pages.dart',
}
texts = {name: path.read_text(encoding='utf-8') for name, path in files.items()}
checks = []

def check(label, condition):
    checks.append((label, bool(condition)))

check('MapController has active request route synchronizer', 'Future<void> syncActiveRequestRoute({' in texts['map_controller'])
check('route identity includes request revision and coordinates', "final key = '$requestId:$routeRevision:'" in texts['map_controller'])
check('server route geometry is applied immediately', "provider: 'server_route_change'" in texts['map_controller'])
check('restored request gets immediate local route', 'buildLocalRoute(' in texts['map_controller'])
check('restored request upgrades to Mapbox smart route', 'final resolved = await _locationService.buildSmartRoute(' in texts['map_controller'])
check('stale async route responses are rejected', 'generation != _activeRequestRouteGeneration' in texts['map_controller'])
check('planning reset clears active request route identity', '_clearActiveRequestRouteSync();' in texts['map_controller'])

check('home restores searching request route', '_syncSearchingRequestMap(ride, map);' in texts['home'])
check('home restores active request after foreground', 'unawaited(_restoreActiveRequestAfterResume());' in texts['home'])
check('home restores origin and destination input text', 'pickupController.text = pickupAddress;' in texts['home'] and 'destinationController.text = destinationAddress;' in texts['home'])
check('home route key tracks revision and both endpoints', "final key = '${request.id}:${request.routeRevision}:'" in texts['home'])
check('home does not immediately reload stale route after pickup edit', "changeType: 'pickup'" in texts['home'] and 'final changed = await Navigator.of(context).push<bool>' not in texts['home'])
check('home does not immediately reload stale route after destination edit', "changeType: 'destination'" in texts['home'] and texts['home'].count('await context.read<RideController>().loadActiveRide(') < 4)

check('controller preserves locally newer route during polling', '_mergeRequestPreservingNewerRoute(' in texts['ride_controller'])
check('active restore uses route merge guard', 'currentRequest = _mergeRequestPreservingNewerRoute(' in texts['ride_controller'])
check('request realtime uses route merge guard', 'final effectiveRequest =' in texts['ride_controller'])
check('route merge preserves incoming status and payment fields', 'return incoming.copyWithRouteMutation(' in texts['ride_controller'])

check('route editor decodes backend geometry for searching state', 'List<LatLng> _routeGeometryPoints' in texts['route_change'])
check('route editor updates MapController directly', 'context.read<MapController>().syncActiveRequestRoute(' in texts['route_change'])
check('route editor no longer reloads before applying mutation', 'await controller.loadActiveRide(silent: true);\n      await controller.applyRouteMutationChange(change);' not in texts['route_change'])
check('online adjustment page also updates searching map', texts['route_change'].count('await _syncSearchingRequestMap(context, change);') == 2)

check('dedicated history loads scheduled rides', 'service.scheduledRides()' in texts['history'])
check('dedicated history can cancel schedule', 'keep: false' in texts['history'])
check('dedicated history shows scheduled section', "'Agendadas'" in texts['history'])
check('activity tab loads scheduled rides', '_service.scheduledRides()' in texts['activity'])
check('activity tab can cancel schedule', 'keep: false' in texts['activity'])
check('activity tab shows scheduled section', "'Agendadas'" in texts['activity'])
check('only scheduled status exposes cancel button', "request.status == 'scheduled'" in texts['history'] and "request.status == 'scheduled'" in texts['activity'])

# Simple delimiter validator that ignores strings/comments well enough for Dart sources.
def balanced(text):
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    text = re.sub(r"'''(?:.|\n)*?'''", "''", text)
    text = re.sub(r'"""(?:.|\n)*?"""', '""', text)
    text = re.sub(r"'(?:\\.|[^'\\])*'", "''", text)
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    pairs = {')': '(', ']': '[', '}': '{'}
    stack = []
    for char in text:
        if char in '([{':
            stack.append(char)
        elif char in pairs:
            if not stack or stack.pop() != pairs[char]:
                return False
    return not stack

for name, text in texts.items():
    check(f'delimiters balanced: {name}', balanced(text))

changed = []
for path in ROOT.rglob('*'):
    if not path.is_file():
        continue
    rel = path.relative_to(ROOT)
    baseline = BASELINE / rel
    if not baseline.exists() or baseline.read_bytes() != path.read_bytes():
        changed.append(rel.as_posix())
product_changes = [p for p in changed if p.startswith(('apps/', 'supabase/'))]
check('no driver app files changed', not any(p.startswith('apps/driver_app/') for p in product_changes))
check('no Supabase files changed', not any(p.startswith('supabase/') for p in product_changes))
check('all product changes are inside client_app', all(p.startswith('apps/client_app/') for p in product_changes))

previous = subprocess.run(
    [sys.executable, str(ROOT / 'scripts/verify_hotfix_10_40_38.py')],
    cwd=ROOT,
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)
check('Hotfix 10.40.38 regression verifier passes', previous.returncode == 0 and '15/15 checks passed' in previous.stdout)

failed = [label for label, ok in checks if not ok]
for index, (label, ok) in enumerate(checks, 1):
    print(f'[{"OK" if ok else "FAIL"}] {index:02d} - {label}')
print(f'\nResult: {len(checks)-len(failed)}/{len(checks)} checks passed.')
if failed:
    print('\nChanged product files:')
    print('\n'.join(product_changes))
    print('\nPrevious verifier output:')
    print(previous.stdout)
    sys.exit(1)
