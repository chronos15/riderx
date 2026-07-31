from __future__ import annotations

from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]

CHECKS: list[tuple[str, Path, tuple[str, ...]]] = [
    (
        "Gateway Pix Asaas 10.46.3",
        ROOT / "supabase/functions/pix_payment_gateway/index.ts",
        (
            "const VERSION = '10.46.3'",
            "hydrateTransactionQr",
            "loadQrWithRetry",
            "cancel_ride_secure_rpc",
        ),
    ),
    (
        "Webhook resiliente",
        ROOT / "supabase/functions/asaas_webhook/index.ts",
        (
            "const VERSION = '10.46.3'",
            "RIDERX_HEALTH_CHECK",
            "EdgeRuntime",
            "payment_webhook_events",
            "queued: true",
        ),
    ),
    (
        "Diagnóstico e reprocessamento Admin",
        ROOT / "supabase/functions/asaas_gateway_admin/index.ts",
        (
            "const VERSION = '10.46.3'",
            "requeuePendingWebhookEvents",
            "retry_webhooks",
            "webhook_http_status",
        ),
    ),
    (
        "Migration multigateway",
        ROOT / "supabase/migrations/042_hotfix_10_46_3_asaas_pix_webhook_reliability.sql",
        (
            "normalize_stripe_only_provider",
            "not in ('stripe', 'asaas')",
            "normalize_hybrid_payment_on_finish",
            "idx_payment_webhook_events_pending_provider",
        ),
    ),
    (
        "Publicação completa",
        ROOT / "executar_hotfix_10_46_3.ps1",
        (
            "'pix_payment_gateway'",
            "'asaas_gateway_admin'",
            "'asaas_webhook'",
            "'--no-verify-jwt'",
            "Test-AsaasConnection",
        ),
    ),
    (
        "Cliente com mensagens reais",
        ROOT / "apps/client_app/lib/services/ride_service.dart",
        (
            "_functionErrorMessage",
            "pix_payment_gateway",
            "backend 10.46.3",
            "refreshSession",
        ),
    ),
]

failed = False
for name, path, needles in CHECKS:
    if not path.is_file():
        print(f"[FAIL] {name}: arquivo ausente: {path.relative_to(ROOT)}")
        failed = True
        continue
    content = path.read_text(encoding="utf-8")
    missing = [needle for needle in needles if needle not in content]
    if missing:
        print(f"[FAIL] {name}: ausente: {', '.join(missing)}")
        failed = True
    else:
        print(f"[OK] {name}")

if failed:
    sys.exit(1)
print("[OK] Hotfix 10.46.3 validado estruturalmente.")
