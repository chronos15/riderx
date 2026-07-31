#!/usr/bin/env python3
from __future__ import annotations

from pathlib import Path
import hashlib
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = Path('/mnt/data/riderx_104035_baseline')
checks: list[tuple[str, bool]] = []


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding='utf-8')


def check(label: str, condition: bool) -> None:
    checks.append((label, bool(condition)))


def balanced(source: str) -> bool:
    pairs = {')': '(', ']': '[', '}': '{'}
    stack: list[str] = []
    quote: str | None = None
    escaped = False
    line_comment = False
    block_comment = False
    i = 0
    while i < len(source):
        ch = source[i]
        nxt = source[i + 1] if i + 1 < len(source) else ''
        if line_comment:
            if ch == '\n':
                line_comment = False
            i += 1
            continue
        if block_comment:
            if ch == '*' and nxt == '/':
                block_comment = False
                i += 2
            else:
                i += 1
            continue
        if quote:
            if escaped:
                escaped = False
            elif ch == '\\':
                escaped = True
            elif ch == quote:
                quote = None
            i += 1
            continue
        if ch == '/' and nxt == '/':
            line_comment = True
            i += 2
            continue
        if ch == '/' and nxt == '*':
            block_comment = True
            i += 2
            continue
        if ch in ('\'', '"'):
            quote = ch
            i += 1
            continue
        if ch in '([{':
            stack.append(ch)
        elif ch in ')]}':
            if not stack or stack.pop() != pairs[ch]:
                return False
        i += 1
    return not stack and quote is None and not block_comment

trip = read('apps/client_app/lib/widgets/trip_planner_sheet.dart')
home = read('apps/client_app/lib/views/home/client_home_page.dart')
location = read('apps/client_app/lib/services/location_service.dart')
ride_service = read('apps/client_app/lib/services/ride_service.dart')
change_page = read('apps/client_app/lib/views/home/ride_route_change_page.dart')
map_view = read('apps/client_app/lib/widgets/mapbox_app_map_view.dart')
map_models = read('apps/client_app/lib/widgets/map_models.dart')
controller = read('apps/client_app/lib/controllers/ride_controller.dart')
request_model = read('apps/client_app/lib/models/ride_request_model.dart')
ride_model = read('apps/client_app/lib/models/ride_model.dart')
route_fn = read('supabase/functions/route_directions/index.ts')
update_fn = read('supabase/functions/update_ride_route/index.ts')
checkout = read('supabase/functions/create_payment_checkout/index.ts')
webhook = read('supabase/functions/stripe_payment_webhook/index.ts')
connect = read('supabase/functions/_shared/stripe_connect.ts')
migration = read('supabase/migrations/036_hotfix_10_40_35_client_route_editing_pickup_candidates.sql')

check('ícone de localização existe nos dois campos', trip.count('quickActionIcon: Icons.my_location_rounded') == 2)
check('partida e destino usam callbacks distintos', 'onUseCurrentPickupLocation' in trip and 'onUseCurrentDestinationLocation' in trip)
check('opção rápida acompanha o campo ativo', "'Usar minha localização como partida'" in trip and "'Usar minha localização como destino'" in trip)
check('localização atual mantém serviço e precisão existentes', 'LocationAccuracy.bestForNavigation' in location)

check('modelo dos pontos sugeridos existe', (ROOT / 'apps/client_app/lib/models/pickup_candidate_model.dart').exists())
check('cliente chama action pickup_candidates', "'action': 'pickup_candidates'" in location)
check('cliente limita apresentação a três pontos', '.take(3)' in location)
check('backend possui gerador de pontos de embarque', 'buildPickupCandidates' in route_fn)
check('pontos são encaixados em rota viária', 'snapPickupSeed' in route_fn and 'driving-traffic' in route_fn)
check('Mapbox solicita aproximação pelo meio-fio', "url.searchParams.set('approaches', 'curb;unrestricted')" in route_fn)
check('pontos distantes demais são rejeitados', 'haversineMeters(origin, item.point) > 140' in route_fn)
check('duplicatas próximas são removidas', '< 13' in route_fn)
check('candidatos complementares seguem a geometria da rua', 'pointAlongLine(reference.geometry' in route_fn)
check('mapa possui marcador específico de embarque', 'class MapPickupMarker' in map_models)
check('Mapbox renderiza candidatos sem recriar o mapa', '_syncPickupCandidates()' in map_view and 'CircleAnnotationManager' in map_view)
check('seleção no mapa escolhe apenas candidato próximo', 'nearestMeters <= 65' in home)
check('modalidade leva à seleção do ponto antes do request', 'onConfirm: _preparePickupSelection' in home)
check('corrida só é criada após confirmar candidato', 'Future<void> _confirmPickupSelection()' in home and 'await _requestRide();' in home)

check('tela de alteração de rota existe', (ROOT / 'apps/client_app/lib/views/home/ride_route_change_page.dart').exists())
check('partida é bloqueada após embarque na interface', "status != 'in_progress'" in home and 'boardingConfirmedAt == null' in home)
check('destino permanece editável durante a viagem', "'in_progress'," in home and "changeType: 'destination'" in home)
check('editor possui busca e localização atual', 'searchPlaces(' in change_page and '_useCurrentLocation()' in change_page)
check('editor exibe preço antigo, novo e diferença', "result['old_price']" in change_page and "result['new_price']" in change_page and "result['price_delta']" in change_page)
check('cobrança complementar possui página própria', 'class RouteAdjustmentPaymentPage' in change_page)
check('rota só aplica depois da confirmação financeira', 'A nova rota só será enviada ao motorista depois da confirmação.' in change_page)
check('cancelamento mantém rota atual', "label: 'Manter rota atual'" in change_page)
check('nenhuma referência inválida _allowPop no editor principal', '_allowPop' not in change_page.split('class RouteAdjustmentPaymentPage')[0])

check('serviço expõe updateRideRoute', 'Future<Map<String, dynamic>> updateRideRoute' in ride_service)
check('serviço expõe cancelamento do ajuste', 'cancelRideRouteChange' in ride_service)
check('checkout aceita route_change_id', "'route_change_id': routeChangeId" in ride_service)

check('migration cria ride_route_changes', 'create table if not exists public.ride_route_changes' in migration)
check('migration habilita RLS', 'alter table public.ride_route_changes enable row level security' in migration)
check('cliente não escreve ajuste diretamente', 'ride_route_changes_no_direct_insert' in migration and 'with check (false)' in migration)
check('existe apenas um ajuste pendente por corrida', 'uq_pending_route_change_per_request' in migration)
check('revisão da rota existe em request e ride', migration.count('add column if not exists route_revision') == 2)
check('pagamento distingue route_adjustment', "'route_adjustment'" in migration)
check('RPC exige cobrança aprovada para aumento', "pt.status = 'approved'" in migration and "pt.payment_purpose = 'route_adjustment'" in migration)
check('RPC bloqueia alteração da origem após embarque', 'A origem não pode ser alterada após o embarque.' in migration)
check('RPC atualiza geometria geográfica da origem e destino', migration.count('st_makepoint') >= 2)
check('finish é bloqueado enquanto ajuste está pendente', 'block_ride_finish_during_route_change' in migration and 'before update of status on public.rides' in migration)
check('matching é refeito quando ainda searching', "if v_request.status = 'searching'" in migration and 'create_nearby_driver_offers' in migration)
check('valor final soma tarifa e ajustes', "payment_purpose in ('ride_fare','route_adjustment')" in migration)

check('Edge recalcula rota com Mapbox', 'routeEstimate(' in update_fn and 'driving-traffic' in update_fn)
check('Edge recalcula tarifa autoritativa', "admin.rpc('calculate_ride_options_rpc'" in update_fn)
check('aumento online vira cobrança complementar', 'additionalCharge' in update_fn and 'requires_payment: true' in update_fn)
check('redução online vira estorno parcial', 'refundRouteDifference' in update_fn and 'refundAmount' in update_fn)
check('estorno possui idempotência Stripe', '`route-refund-${routeChangeId}-${transaction.id}-' in update_fn)
check('retomada evita saga financeira abandonada', 'resumeRouteChange' in update_fn and 'refundsForRouteChange' in update_fn)
check('ações concorrentes reutilizam ajuste existente', 'pendingResult.data' in update_fn and 'resumeRouteChange(admin, user.id' in update_fn)
check('motorista é notificado após aplicação', 'notifyDriver' in update_fn and "eventType: 'ride_route_changed'" in update_fn)
check('origem é rejeitada em in_progress no servidor', "status === 'in_progress'" in update_fn and 'A origem só pode ser alterada antes do embarque.' in update_fn)

check('checkout carrega route change com RLS do cliente', "from('ride_route_changes')" in checkout and ".eq('client_id', userId)" in checkout)
check('transação usa payment_purpose route_adjustment', "paymentPurpose: routeChangeId ? 'route_adjustment'" in checkout)
check('checkout aplica RPC apenas quando aprovado', "mapped.transaction === 'approved'" in checkout and "apply_ride_route_change_rpc" in checkout)
check('webhook também aplica ajuste idempotentemente', "transaction.payment_purpose === 'route_adjustment'" in webhook and 'apply_ride_route_change_rpc' in webhook)
check('repasse considera tarifa e ajustes líquidos', ".in('payment_purpose', ['ride_fare', 'route_adjustment'])" in connect and 'netPaid' in connect)

check('modelos carregam route_revision', 'routeRevision' in request_model and 'routeRevision' in ride_model)
check('modelos carregam last_route_change_at', 'lastRouteChangeAt' in request_model and 'lastRouteChangeAt' in ride_model)
check('Realtime força nova rota ao mudar revisão', 'routeChanged || liveRoutePoints.isEmpty' in controller and 'if (routeChanged) _resetLiveRouteGeometry();' in controller)
check('rota nativa anterior ao ajuste é ignorada', 'route.updatedAt!.isBefore(lastRouteChangeAt)' in controller)

for path in [
    'apps/client_app/lib/widgets/trip_planner_sheet.dart',
    'apps/client_app/lib/views/home/client_home_page.dart',
    'apps/client_app/lib/views/home/ride_route_change_page.dart',
    'apps/client_app/lib/services/location_service.dart',
    'apps/client_app/lib/services/ride_service.dart',
]:
    check(f'delimitadores balanceados: {path}', balanced(read(path)))

# Escopo: o app motorista deve permanecer byte a byte igual ao pacote 10.40.34.
driver_unchanged = BASELINE.exists()
if driver_unchanged:
    current = ROOT / 'apps/driver_app'
    base = BASELINE / 'apps/driver_app'
    current_files = {p.relative_to(current): p for p in current.rglob('*') if p.is_file()}
    base_files = {p.relative_to(base): p for p in base.rglob('*') if p.is_file()}
    driver_unchanged = current_files.keys() == base_files.keys()
    if driver_unchanged:
        for rel, path in current_files.items():
            if hashlib.sha256(path.read_bytes()).digest() != hashlib.sha256(base_files[rel].read_bytes()).digest():
                driver_unchanged = False
                break
check('app motorista não foi alterado', driver_unchanged)

failed = [label for label, ok in checks if not ok]
for index, (label, ok) in enumerate(checks, 1):
    print(f'[{"OK" if ok else "FALHA"}] {index:02d} - {label}')
print(f'\nResultado: {len(checks) - len(failed)}/{len(checks)} verificações aprovadas.')
if failed:
    print('Falhas:')
    for label in failed:
        print(f'- {label}')
    sys.exit(1)
