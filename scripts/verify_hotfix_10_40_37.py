#!/usr/bin/env python3
from __future__ import annotations
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
checks: list[tuple[str, bool]] = []

def read(path: str) -> str:
    return (ROOT / path).read_text(encoding='utf-8')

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
        if three in ("'''", '"""'): triple = three; i += 3; continue
        if ch in ("'", '"', '`'): quote = ch; i += 1; continue
        if ch in '([{': stack.append(ch)
        elif ch in ')]}':
            if not stack or stack.pop() != pairs[ch]: return False
        i += 1
    return not stack and quote is None and triple is None and not block_comment

controller = read('apps/client_app/lib/controllers/ride_controller.dart')
route_page = read('apps/client_app/lib/views/home/ride_route_change_page.dart')
ride_model = read('apps/client_app/lib/models/ride_model.dart')
request_model = read('apps/client_app/lib/models/ride_request_model.dart')
home = read('apps/client_app/lib/views/home/client_home_page.dart')
planner = read('apps/client_app/lib/widgets/trip_planner_sheet.dart')
ride_service = read('apps/client_app/lib/services/ride_service.dart')
notification = read('apps/client_app/lib/services/notification_service.dart')
app = read('apps/client_app/lib/app.dart')
main = read('apps/client_app/lib/main.dart')
saved_model = read('apps/client_app/lib/models/saved_passenger_model.dart')
migration = read('supabase/migrations/038_hotfix_10_40_37_scheduled_rides_passengers_route_refresh.sql')
request_edge = read('supabase/functions/request_ride/index.ts')
process_edge = read('supabase/functions/process_scheduled_rides/index.ts')
respond_edge = read('supabase/functions/respond_scheduled_ride/index.ts')
push = read('supabase/functions/_shared/push.ts')
driver_page = read('apps/driver_app/lib/views/home/driver_operation_page.dart')
driver_notification = read('apps/driver_app/lib/services/notification_service.dart')
driver_controller = read('apps/driver_app/lib/controllers/driver_controller.dart')
free_drive = read('apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt')
offer_notification = read('apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXRideOfferNotification.kt')

# Destination route refresh.
check('route mutation updates in-memory request coordinates', 'currentRequest = currentRequest?.copyWithRouteMutation' in controller)
check('route mutation updates in-memory ride coordinates', 'currentRide = currentRide?.copyWithRouteMutation' in controller)
check('server Mapbox geometry is decoded', "final geometry = change['route_geometry'];" in controller)
check('server geometry is projected from current driver position', 'LiveRouteTracker.advance(' in controller and 'route: routeGeometry' in controller)
check('new geometry endpoint is validated', '_routeEndsAtCurrentTarget(immediate)' in controller)
check('new geometry is published immediately', 'liveRoutePoints = immediate;' in controller)
check('stale driver route endpoint is rejected', '_routeEndsAtCurrentTarget(points)' in controller)
check('route change page applies mutation payload', route_page.count('applyRouteMutationChange(change)') >= 2)
check('route change page no nested duplicate list view', 'child: ListView(\n        child: ListView(' not in route_page)
check('request model preserves route mutation', 'RideRequestModel copyWithRouteMutation' in request_model)
check('ride model preserves route mutation', 'RideModel copyWithRouteMutation' in ride_model)

# Scheduling UI/client.
check('planner exposes schedule value', 'final DateTime? scheduledFor;' in planner)
check('Ir agora chip opens schedule picker', "label: _scheduleLabel" in planner and '_openSchedulePicker' in planner)
check('schedule picker chooses date', 'showDatePicker(' in planner)
check('schedule picker chooses time', 'showTimePicker(' in planner)
check('schedule minimum is twenty minutes', 'Duration(minutes: 20)' in planner)
check('schedule maximum is ninety days', 'Duration(days: 90)' in planner)
check('home sends scheduled timestamp', 'scheduledFor: _scheduledFor' in home)
check('service serializes scheduled timestamp as UTC', "'scheduled_for': scheduledFor.toUtc().toIso8601String()" in ride_service)
check('scheduled request does not replace active tracking state', "if (created.status == 'scheduled')" in controller)
check('scheduled request opens prepayment when required', "['awaiting_payment', 'scheduled'].contains(status)" in home)

# Scheduling backend/notification.
check('migration adds scheduled status', "'scheduled', 'awaiting_payment'" in migration)
check('scheduled rows excluded from active unique index', "where status in (\n    'awaiting_payment'" in migration)
check('scheduled creation expires premature offers', "offers_expired_before_commit" in migration)
check('scheduled activation requires explicit confirmation', "reason','confirmation_required'" in migration)
check('confirmed schedule starts matching only when due', 'create_nearby_driver_offers(v_request.id, 12)' in migration)
check('processor selects reminder window fifteen minutes', '15 * 60 * 1000' in process_edge)
check('processor sends actionable confirmation event', "eventType: 'scheduled_ride_confirmation'" in process_edge)
check('processor starts due confirmed trip', "result.activated === true" in process_edge and 'sendOfferPushes(current)' in process_edge)
check('processor handles missing confirmation at due time', "result.reason === 'confirmation_required'" in process_edge)
check('notification exposes Sim action', "_scheduledKeepAction" in notification and "'Sim'" in notification)
check('notification exposes Não action', "_scheduledCancelAction" in notification and "'Não'" in notification)
check('background FCM handler is registered', 'FirebaseMessaging.onBackgroundMessage(riderXClientFirebaseBackgroundHandler);' in main)
check('app sends schedule action to backend', 'respondScheduledRide(' in app)
check('No refunds approved online payment', 'refundRideRequestPayment(admin, rideRequestId, 0)' in respond_edge)
check('No cancels pending payment intent', 'cancel-scheduled-' in respond_edge and 'payment_intents/' in respond_edge)
check('data-only push is high priority', 'dataOnly?: boolean;' in push and "priority: 'HIGH'" in push)

# Passenger history/client.
check('saved passenger model exists', 'class SavedPassengerModel' in saved_model)
check('planner opens passenger bottom sheet', '_PassengerPickerSheet' in planner)
check('planner can add passenger', "'Adicionar passageiro'" in planner and 'savePassenger(' in planner)
check('planner can delete passenger', 'deletePassenger(item.id)' in planner)
check('client sends passenger name', 'passengerName: _selectedPassenger?.name' in home)
check('client sends passenger phone', 'passengerPhone: _selectedPassenger?.phone' in home)
check('migration creates saved passenger table', 'create table if not exists public.saved_ride_passengers' in migration)
check('saved passenger table has RLS', 'alter table public.saved_ride_passengers enable row level security' in migration)
check('saved passenger phone is normalized', 'normalize_ride_passenger_phone' in migration)
check('passenger copies into accepted ride', 'trg_copy_passenger_to_ride' in migration)

# Driver receives chosen passenger.
check('driver compact offer displays passenger', "'Buscar $passengerName'" in driver_page)
check('driver details display passenger', "'Passageiro: $passengerName'" in driver_page)
check('Free Drive payload includes passenger', "'passenger_name': request['passenger_name']" in driver_notification)
check('notification fallback restores passenger', "'passenger_name': payload['passenger_name']" in driver_controller)
check('native Free Drive displays passenger', 'append("Passageiro: ").append(passenger)' in free_drive)
check('native notification displays passenger', 'append("Passageiro: ").append(passenger)' in offer_notification)
check('scheduled offer push includes passenger', 'passenger_name: request.passenger_name' in process_edge)

# Safety and structure.
for path in [
    'apps/client_app/lib/app.dart',
    'apps/client_app/lib/controllers/ride_controller.dart',
    'apps/client_app/lib/main.dart',
    'apps/client_app/lib/models/ride_model.dart',
    'apps/client_app/lib/models/ride_request_model.dart',
    'apps/client_app/lib/models/saved_passenger_model.dart',
    'apps/client_app/lib/services/notification_service.dart',
    'apps/client_app/lib/services/ride_service.dart',
    'apps/client_app/lib/views/home/client_home_page.dart',
    'apps/client_app/lib/views/home/ride_route_change_page.dart',
    'apps/client_app/lib/widgets/trip_planner_sheet.dart',
    'apps/driver_app/lib/controllers/driver_controller.dart',
    'apps/driver_app/lib/services/notification_service.dart',
    'apps/driver_app/lib/views/home/driver_operation_page.dart',
    'supabase/functions/_shared/push.ts',
    'supabase/functions/process_scheduled_rides/index.ts',
    'supabase/functions/request_ride/index.ts',
    'supabase/functions/respond_scheduled_ride/index.ts',
]:
    check(f'delimiters balanced: {path}', balanced(read(path)))

check('migration ends with PostgREST reload', "notify pgrst, 'reload schema';" in migration)
check('payment and ride finish flows are not rewritten', 'finish_ride' not in process_edge and 'payment_methods' not in process_edge)

failed = [label for label, ok in checks if not ok]
for index, (label, ok) in enumerate(checks, 1):
    print(f'[{"OK" if ok else "FAIL"}] {index:02d} - {label}')
print(f'\nResult: {len(checks) - len(failed)}/{len(checks)} checks passed.')
if failed:
    print('Failures:')
    for label in failed:
        print(f'- {label}')
    sys.exit(1)
