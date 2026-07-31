from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

PATHS = {
    "migration": ROOT / "supabase/migrations/035_hotfix_10_40_32_queued_rides_real_offer_map.sql",
    "accept_edge": ROOT / "supabase/functions/accept_ride/index.ts",
    "request_edge": ROOT / "supabase/functions/request_ride/index.ts",
    "cancel_edge": ROOT / "supabase/functions/cancel_ride/index.ts",
    "queue_helper": ROOT / "supabase/functions/_shared/queued_ride.ts",
    "driver_controller": ROOT / "apps/driver_app/lib/controllers/driver_controller.dart",
    "driver_page": ROOT / "apps/driver_app/lib/views/home/driver_operation_page.dart",
    "driver_service": ROOT / "apps/driver_app/lib/services/ride_service.dart",
    "driver_app": ROOT / "apps/driver_app/lib/app.dart",
    "client_controller": ROOT / "apps/client_app/lib/controllers/ride_controller.dart",
    "client_map": ROOT / "apps/client_app/lib/widgets/native_driver_tracking_map.dart",
    "client_native": ROOT / "apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientRideMap.kt",
    "client_page": ROOT / "apps/client_app/lib/views/home/client_home_page.dart",
    "client_location": ROOT / "apps/client_app/lib/services/location_service.dart",
    "client_tracking_activity": ROOT / "apps/client_app/lib/services/ride_tracking_activity_service.dart",
    "report": ROOT / "docs/HOTFIX_10_40_32_QUEUED_RIDES_REAL_OFFER_MAP.md",
    "marker": ROOT / "HOTFIX_10_40_32_APPLIED.txt",
}

for label, path in PATHS.items():
    if not path.is_file():
        raise SystemExit(f"Arquivo obrigatório ausente ({label}): {path.relative_to(ROOT)}")

text = {label: path.read_text(encoding="utf-8") for label, path in PATHS.items()}

checks = {
    "status queued no banco": "'queued'" in text["migration"],
    "trava de uma ativa": "uq_active_ride_per_driver" in text["migration"],
    "trava de uma futura": "uq_queued_ride_per_driver" in text["migration"],
    "âncora no destino atual": "driver_dispatch_anchor" in text["migration"],
    "aceite atômico pela oferta": "accept_driver_offer_rpc" in text["migration"],
    "aceite idempotente": "'idempotent', true" in text["migration"],
    "promoção por trigger": "trg_promote_next_queued_ride" in text["migration"],
    "pagamento físico bloqueia promoção": "new.payment_channel = 'physical'" in text["migration"],
    "pagamento físico bloqueia nova oferta": "coalesce(r.payment_status, 'pending') <> 'paid'" in text["migration"] and "driver_has_queue_capacity" in text["migration"],
    "RPC real do app sobrescrita": "refresh_driver_dynamic_offers_rpc" in text["migration"],
    "RPC do cliente sanitiza A": "driver_current_ride" in text["migration"] and "driver_current_navigation_route" in text["migration"],
    "RPCs não anônimas": "revoke all on function public.accept_driver_offer_rpc(uuid) from public, anon" in text["migration"],
    "edge aceita offer id": "ride_offer_id" in text["accept_edge"] and "accept_driver_offer_rpc" in text["accept_edge"],
    "push inclui coordenadas": "pickup_lat" in text["request_edge"] and "destination_lat" in text["request_edge"],
    "promoção mantém online": ".update({ is_online: true" in text["queue_helper"],
    "cancelamento restaura online": "onlineRecovery" in text["cancel_edge"] and ".update({ is_online: true" in text["cancel_edge"],
    "cancelar B não gera falsa promoção": "cancelled_queued_ride" in text["cancel_edge"],
    "driver mantém fila": "RideModel? queuedRide" in text["driver_controller"],
    "driver continua assinando ofertas": "canReceiveNextRide" in text["driver_controller"],
    "aceite com timeout": ".timeout(const Duration(seconds: 18))" in text["driver_controller"],
    "recuperação idempotente": "_recoverAcceptedRequest" in text["driver_controller"],
    "rota real da chamada": "_loadIncomingOfferRoute" in text["driver_controller"],
    "sem fallback reto na chamada": text["driver_controller"].count("allowLocalFallback: false") >= 2,
    "mapa real na apresentação": "class _IncomingRideRealMap" in text["driver_page"] and "AppMapView(" in text["driver_page"],
    "card compacto durante A": "compact: true" in text["driver_page"] and "Próxima corrida" in text["driver_page"],
    "notificação preservada até login": "_pendingNotificationData" in text["driver_app"],
    "notificação repassa payload completo": "notificationData: Map<String, dynamic>.from(data)" in text["driver_app"] and "notificationData" in text["driver_controller"],
    "aceite nativo ignora releitura e GPS": "As ações nativas não dependem" in text["driver_controller"] and "normalizedAction == 'accept'" in text["driver_controller"],
    "serviço aceita parâmetros nomeados": "String? rideOfferId" in text["driver_service"],
    "cliente entende queued": "queuedApproachWaypoint" in text["client_controller"],
    "cliente usa rota selecionada de A": "RideNavigationRouteModel.fromMap" in text["client_controller"],
    "cliente remove trecho já percorrido de A": "selectedSnapshot.remainingPoints" in text["client_controller"],
    "cliente concatena trechos reais": "_buildQueuedDriverRoute" in text["client_controller"] and "allowLocalFallback: false" in text["client_controller"],
    "waypoint enviado ao nativo": "intermediateStop" in text["client_map"],
    "waypoint quadrado Kotlin": "createIntermediateSquareBitmap" in text["client_native"],
    "texto da fila no cliente": "Motorista finalizando outra viagem" in text["client_controller"] and "O quadrado mostra" in text["client_page"],
    "card do motorista visível em queued": "status == 'queued' || status == 'driver_arriving'" in text["client_page"],
    "atividade persistente entende queued": "['queued', 'accepted', 'driver_arriving', 'driver_arrived']" in text["client_tracking_activity"] and "Motorista disponível em" in text["client_tracking_activity"],
    "sem rastro reintroduzido": "traveledTrailPoints" not in text["client_native"],
}

failed = [name for name, passed in checks.items() if not passed]
if failed:
    raise SystemExit("Falhas estruturais:\n- " + "\n- ".join(failed))


def validate_delimiters(source: str, label: str) -> None:
    stack: list[tuple[str, int]] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    state = "code"
    quote = ""
    triple = False
    i = 0
    while i < len(source):
        ch = source[i]
        nxt = source[i + 1] if i + 1 < len(source) else ""
        if state == "code":
            if ch == "/" and nxt == "/":
                state = "line"; i += 2; continue
            if ch == "/" and nxt == "*":
                state = "block"; i += 2; continue
            if ch in ("'", '"'):
                quote = ch
                triple = source[i:i + 3] == ch * 3
                state = "string"
                i += 3 if triple else 1
                continue
            if ch in "([{":
                stack.append((ch, i))
            elif ch in ")]}":
                if not stack or stack[-1][0] != pairs[ch]:
                    raise SystemExit(f"Delimitador inválido em {label}: {ch}@{i}")
                stack.pop()
        elif state == "line":
            if ch == "\n": state = "code"
        elif state == "block":
            if ch == "*" and nxt == "/": state = "code"; i += 2; continue
        elif state == "string":
            if ch == "\\": i += 2; continue
            if triple:
                if source[i:i + 3] == quote * 3: state = "code"; i += 3; continue
            elif ch == quote:
                state = "code"
        i += 1
    if state not in ("code", "line"):
        raise SystemExit(f"Comentário/string não encerrado em {label}: {state}")
    if stack:
        raise SystemExit(f"Delimitadores não fechados em {label}: {stack[-5:]}")

for label in (
    "driver_controller", "driver_page", "driver_service", "driver_app",
    "client_controller", "client_map", "client_native", "client_page",
    "client_location", "client_tracking_activity",
):
    validate_delimiters(text[label], label)

migration = text["migration"]
if migration.count("$$") != 22:
    raise SystemExit(f"Migration com blocos $$ inesperados: {migration.count('$$')}")
if migration.lower().count("create or replace function public.") != 11:
    raise SystemExit("Quantidade inesperada de funções na migration 035.")
if migration.lower().count("\n$$;") != 11:
    raise SystemExit("Uma ou mais funções SQL não foram encerradas com $$;.")

print(f"Hotfix 10.40.32 validado: {len(checks)} verificações estruturais aprovadas.")
