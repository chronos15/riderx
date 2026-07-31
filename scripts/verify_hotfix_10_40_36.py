#!/usr/bin/env python3
from __future__ import annotations

from pathlib import Path
import hashlib
import sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = Path('/mnt/data/riderx_104036_baseline')
checks: list[tuple[str, bool]] = []


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding='utf-8')


def check(label: str, condition: bool) -> None:
    checks.append((label, bool(condition)))


def balanced(source: str) -> bool:
    pairs = {')': '(', ']': '[', '}': '{'}
    stack: list[str] = []
    quote: str | None = None
    triple: str | None = None
    escaped = False
    line_comment = False
    block_comment = False
    i = 0
    while i < len(source):
        ch = source[i]
        nxt = source[i + 1] if i + 1 < len(source) else ''
        three = source[i:i + 3]
        if line_comment:
            if ch == '\n': line_comment = False
            i += 1; continue
        if block_comment:
            if ch == '*' and nxt == '/': block_comment = False; i += 2
            else: i += 1
            continue
        if triple:
            if three == triple: triple = None; i += 3
            else: i += 1
            continue
        if quote:
            if escaped: escaped = False
            elif ch == '\\': escaped = True
            elif ch == quote: quote = None
            i += 1; continue
        if ch == '/' and nxt == '/': line_comment = True; i += 2; continue
        if ch == '/' and nxt == '*': block_comment = True; i += 2; continue
        if three in ("'''", '\"\"\"'): triple = three; i += 3; continue
        if ch in ("'", '"'): quote = ch; i += 1; continue
        if ch in '([{': stack.append(ch)
        elif ch in ')]}':
            if not stack or stack.pop() != pairs[ch]: return False
        i += 1
    return not stack and quote is None and triple is None and not block_comment

home = read('apps/client_app/lib/views/home/client_home_page.dart')
controller = read('apps/client_app/lib/controllers/ride_controller.dart')
map_controller = read('apps/client_app/lib/controllers/map_controller.dart')
app_map = read('apps/client_app/lib/widgets/app_map_view.dart')
mapbox_map = read('apps/client_app/lib/widgets/mapbox_app_map_view.dart')
payment_page = read('apps/client_app/lib/views/home/payment_receipt_page.dart')
planner = read('apps/client_app/lib/widgets/trip_planner_sheet.dart')
checkout = read('supabase/functions/create_payment_checkout/index.ts')
migration = read('supabase/migrations/037_hotfix_10_40_36_client_map_payment_reset.sql')
native_map = read('apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientRideMap.kt')
native_widget = read('apps/client_app/lib/widgets/native_driver_tracking_map.dart')

# Polyline after route edit.
check('controller compares request route revision', 'previousRequestRouteRevision' in controller)
check('controller compares ride route revision', 'previousRideRouteRevision' in controller)
check('controller compares pickup and destination coordinates', 'previousPickupKey' in controller and 'previousDestinationKey' in controller)
check('route change invalidates old client geometry immediately', 'if (serverRouteChanged) _resetLiveRouteGeometry();' in controller)
check('route change forces tracking route refresh', 'trackingChanged || serverRouteChanged' in controller and 'serverRouteChanged ||' in controller)
check('live route key contains revision and target coordinate', "${ride.routeRevision}" in controller and "target.lat.toStringAsFixed(6)" in controller)
check('route point key validates finite coordinates', 'static String _routePointKey' in controller and '!lat.isFinite' in controller)

# Pickup candidate camera.
check('selected pickup candidate becomes explicit camera focus', 'final pickupCameraFocus = selectedPickupCandidate?.position;' in home)
check('pickup list selection increments camera command revision', home.count('_pickupCameraRevision++;') >= 4)
check('pickup selection uses close street zoom', 'cameraFocusZoom: 17.45' in home)
check('camera focus has precedence over route fit', 'if (focusChanged && widget.cameraFocus != null)' in mapbox_map)
check('route changes cannot fit full route during pickup selection', 'widget.automaticCameraUpdates &&' in mapbox_map and 'widget.cameraFocus == null' in mapbox_map)
check('style load opens directly at pickup focus', 'widget.cameraFocus ??' in mapbox_map and 'await _moveToCameraFocus(animate: false);' in mapbox_map)
check('camera focus uses explicit street zoom', 'zoom: widget.cameraFocusZoom' in mapbox_map)

# Manual camera only.
check('client tracks manual camera detachment', '_mapCameraDetached' in home and '_markMapCameraDetached' in home)
check('recenter icon only appears after user interaction', 'if (_mapCameraDetached &&' in home and 'Icons.my_location_rounded' in home)
check('fallback map receives user gesture events', 'onScrollListener:' in mapbox_map and 'onZoomListener:' in mapbox_map)
check('fallback does not follow vehicle automatically', 'followVehicle: false' in home)
check('fallback route fit can be disabled', 'automaticCameraUpdates' in app_map and 'automaticCameraUpdates' in mapbox_map)
check('manual fallback recenter uses revision command', '_mapRecenterRevision++' in home and 'recenterRequested' in mapbox_map)
check('native map exposes manual recenter only', 'Future<void> recenter()' in native_widget and "'automaticRecentering': false" in native_widget)
check('native Android never recenters on remote updates', 'Deliberadamente não altera centro, zoom ou bearing aqui.' in native_map)
check('native Android emits camera detached event', 'cameraDetached' in native_map)

# Payment change before acceptance.
check('searching request shows change payment action', "if (status == 'searching')" in home and "label: 'Alterar pagamento'" in home)
check('payment screen allows awaiting and searching', "['awaiting_payment', 'searching'].contains(requestStatus)" in payment_page)
check('approved payment remains eligible before matching', "!['refunded', 'partially_refunded', 'charged_back'].contains(status)" in payment_page)
check('copy clearly states before driver acceptance', 'enquanto a corrida ainda não foi aceita por um motorista' in payment_page)
check('backend accepts payment change while searching', "['awaiting_payment', 'searching'].includes" in checkout)
check('matching is paused before financial action', "prepare_pending_ride_payment_change_rpc" in checkout)
check('approved online payment is fully refunded', 'refundRideRequestPayment(admin, target.requestId, 0)' in checkout)
check('unchanged payment is idempotent no-op', 'unchanged: true' in checkout)
check('closed previous transaction does not block new checkout', "['refunded', 'partially_refunded', 'cancelled', 'failed']" in checkout and 'transaction = null;' in checkout)
check('SQL locks request before pausing matching', 'for update;' in migration and 'prepare_pending_ride_payment_change_rpc' in migration)
check('SQL expires all pending offers', "set status = 'expired'" in migration and "status = 'pending'" in migration)
check('SQL refuses change after rides row exists', migration.count("from public.rides where ride_request_id = v_request.id") >= 2)
check('SQL restarts offers for physical payment', 'create_nearby_driver_offers' in migration and 'if not v_requires_gateway then' in migration)
check('SQL keeps online payment awaiting checkout', "case when v_requires_gateway then 'awaiting_payment'" in migration)
check('payment RPCs are service-role only', migration.count('to service_role;') == 2)

# New ride reset.
check('new ride resets ride state', 'context.read<RideController>().resetFlow();' in home)
check('new ride resets map planning state', 'context.read<MapController>().resetPlanning();' in home)
check('new ride clears both address fields', 'pickupController.clear();' in home and 'destinationController.clear();' in home)
check('new ride clears candidates and selection', '_pickupCandidates = const [];' in home and '_selectedPickupCandidateId = null;' in home)
check('new ride opens planner with origin focus', '_openTripPlanner(destinationFocus: false)' in home)
check('planner title is Planeje sua viagem', "'Planeje sua viagem'" in planner)
check('map controller reset removes pickup destination and route', 'void resetPlanning()' in map_controller and 'pickup = null;' in map_controller and 'destination = null;' in map_controller and 'route = null;' in map_controller)
check('all Nova corrida actions use clean callback', home.count('onPressed: onNewRide ??') >= 2)

# Structure / scope.
for path in [
    'apps/client_app/lib/controllers/map_controller.dart',
    'apps/client_app/lib/controllers/ride_controller.dart',
    'apps/client_app/lib/views/home/client_home_page.dart',
    'apps/client_app/lib/views/home/payment_receipt_page.dart',
    'apps/client_app/lib/widgets/app_map_view.dart',
    'apps/client_app/lib/widgets/mapbox_app_map_view.dart',
    'apps/client_app/lib/widgets/trip_planner_sheet.dart',
]:
    check(f'delimiters balanced: {path}', balanced(read(path)))

check('new migration ends with schema reload', "notify pgrst, 'reload schema';" in migration)
check('edge version advanced to 10.40.36', "const VERSION = '10.40.36';" in checkout)

# No driver app changes.
def tree_hashes(root: Path) -> dict[str, str]:
    return {
        str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in root.rglob('*') if p.is_file() and '.git' not in p.parts
    }

check(
    'driver app unchanged byte for byte',
    BASELINE.exists() and tree_hashes(ROOT / 'apps/driver_app') == tree_hashes(BASELINE / 'apps/driver_app'),
)

failed = [label for label, ok in checks if not ok]
for index, (label, ok) in enumerate(checks, 1):
    print(f'[{"OK" if ok else "FAIL"}] {index:02d} - {label}')
print(f'\nResult: {len(checks) - len(failed)}/{len(checks)} checks passed.')
if failed:
    print('Failures:')
    for label in failed: print(f'- {label}')
    sys.exit(1)
