#!/usr/bin/env python3
"""Validação estrutural e de cenários do Rider X 10.46.6.

Não usa credenciais e não altera banco remoto. A homologação real está em
scripts/test_financial_flow_10_46_6.ps1.
"""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FAILURES: list[str] = []
CHECKS: list[dict[str, object]] = []


def check(name: str, condition: bool, detail: str = "") -> None:
    CHECKS.append({"name": name, "ok": bool(condition), "detail": detail})
    print(f"[{'OK' if condition else 'FAIL'}] {name}{': ' + detail if detail else ''}")
    if not condition:
        FAILURES.append(name if not detail else f"{name}: {detail}")


def text(relative: str) -> str:
    path = ROOT / relative
    check(f"Arquivo presente: {relative}", path.is_file())
    return path.read_text(encoding="utf-8") if path.is_file() else ""


def balanced(source: str, left: str, right: str) -> bool:
    return source.count(left) == source.count(right)


migration = text("supabase/migrations/045_hotfix_10_46_6_financial_stabilization.sql")
webhook = text("supabase/functions/asaas_webhook/index.ts")
queue = text("supabase/functions/_shared/asaas_webhook_queue.ts")
reconciliation = text("supabase/functions/_shared/asaas_reconciliation.ts")
payout_refund = text("supabase/functions/_shared/driver_payout_refund.ts")
asaas = text("supabase/functions/_shared/asaas.ts")
financial = text("supabase/functions/financial_reconciliation/index.ts")
pix = text("supabase/functions/pix_payment_gateway/index.ts")
wallet = text("supabase/functions/driver_wallet/index.ts")
admin_gateway = text("supabase/functions/asaas_gateway_admin/index.ts")
admin_page = text("apps/admin_panel/src/views/finance/FinancePage.tsx")
admin_service = text("apps/admin_panel/src/services/adminService.ts")
driver_service = text("apps/driver_app/lib/services/driver_wallet_service.dart")
deploy_script = text("executar_hotfix_10_46_6.ps1")
flow_script = text("scripts/test_financial_flow_10_46_6.ps1")
config = text("supabase/config.toml")

# Banco e observabilidade
for snippet in [
    "processing_status text not null default 'queued'",
    "processing_attempts integer not null default 0",
    "next_retry_at timestamptz",
    "reconciliation_error text",
    "admin_financial_integrity_report_rpc",
    "topup_paid_without_ledger",
    "approved_not_reflected",
    "provider = 'asaas'",
    "reverse_driver_wallet_topup_rpc",
    "register_unsettled_driver_payout_refund_rpc",
    "finalize_pending_driver_payout_refund_rpc",
    "driver_transfer_refund_actions",
    "topup_refund",
    "pre_transfer_refund_amount",
    "refunded_amount numeric(12,2) not null default 0",
    "topup_refund_without_ledger",
    "transfer_refund_pending_stale",
    "to service_role",
]:
    check(f"Migration contém: {snippet}", snippet in migration)
check("SQL possui blocos dollar-quoted balanceados", migration.count("$$") % 2 == 0)
check("Migration não expõe service role no front-end", "SUPABASE_SERVICE_ROLE_KEY" not in migration)

# Webhook: persistência antes do 200 e fila durável
insert_pos = webhook.find("payment_webhook_events').insert")
response_pos = webhook.find("queued: true")
check("Webhook persiste antes de responder 200", 0 <= insert_pos < response_pos)
check("Webhook valida token em tempo constante", "secureEquals" in webhook)
check("Webhook agenda processamento após persistência", "scheduleBackground(processWithImmediateRetry" in webhook)
check("Webhook retorna 500 somente quando a recepção/persistência falha", "falha de recepção" in webhook)
check("Fila mantém evento não localizado para retentativa", "UnmatchedAsaasEventError" in queue and "'unmatched'" in queue)
check("Fila possui dead letter após tentativas", "attempts >= 12" in queue and "'dead_letter'" in queue)
check("Fila usa estado canônico do provedor", "retrieveCanonical: true" in queue)
check("Fila evita processamento concorrente recente", "processingIsFresh" in queue and "90_000" in financial)
check("Conciliação manual recupera dead letter", "'dead_letter'" in financial and "processing_attempts: 0" in financial and "processing_attempts: 0" in admin_gateway)

# Pagamento/carteira/idempotência
check("Pix da corrida usa conciliação compartilhada", "settleAsaasRidePayment" in pix)
check("Carteira usa conciliação compartilhada", "settleAsaasWalletTopup" in wallet)
check("Recuperação remota usa externalReference", "findAsaasPaymentByExternalReference" in pix and "findAsaasPaymentByExternalReference" in wallet)
check("POST financeiro não é repetido automaticamente", "maxAttempts = ['GET', 'PUT', 'DELETE'].includes(method) ? 3 : 1" in asaas)
check("Busca por referência seleciona cobrança mais recente", "dateCreated" in asaas and "payments.sort" in asaas)
check("Estorno parcial usa referência cumulativa determinística", "refunded-total" in reconciliation)
check("App motorista preserva chave de idempotência após timeout", "_topupAttemptKeys.putIfAbsent" in driver_service and "_topupAttemptKeys.remove" in driver_service)
check("Banco liquida Pix Asaas sem gravar Stripe", "when provider = 'asaas'" in migration and "asaas_payment_id" in migration)
check("Estorno de topup possui RPC idempotente", "where source_key = p_source_key" in migration and "topup_credit_not_posted" in migration)
check("Reversões de repasse possuem registro idempotente", "driver_transfer_refund_actions" in migration and "source_key text not null unique" in migration)
check("Reversão de payout não atualiza diretamente valor pendente", "register_unsettled_driver_payout_refund_rpc" in payout_refund and "pending_refund_reconciliation_amount: pending" not in payout_refund)
check("Finalização de estorno pendente é atômica no banco", "finalize_pending_driver_payout_refund_rpc" in reconciliation)
ride_start = reconciliation.find("export async function settleAsaasRidePayment")
ride_end = reconciliation.find("export async function settleAsaasWalletTopup", ride_start)
ride_body = reconciliation[ride_start:ride_end]
check("Reversão do repasse ocorre antes de gravar refunded_amount", ride_body.find("reverseDriverPayoutForRefund") < ride_body.find("payment_transactions').update"))
topup_start = reconciliation.find("export async function settleAsaasWalletTopup")
topup_end = reconciliation.find("async function locateRidePayment", topup_start)
topup_body = reconciliation[topup_start:topup_end]
check("Reversão da carteira ocorre antes de gravar refunded_amount", topup_body.find("reverse_driver_wallet_topup_rpc") < topup_body.find("driver_wallet_topups').update"))
check("Referências cumulativas usam centavos determinísticos", "refunded-total:${Math.round(currentRefunded * 100)}" in reconciliation)

# Conciliação e segurança
check("Conciliação exige administrador ativo", "Apenas administradores ativos" in financial)
check("Relatório RPC roda com JWT do administrador, não service role", "userClient" in financial and "integrityReport(userClient" in financial)
check("Validação do gateway usa JWT do administrador para relatório", "integrity(supabase)" in admin_gateway)
check("Conciliação cobre webhooks, transações, carteira e repasses", all(term in financial for term in [
    "reconcileWebhooks", "reconcileTransactions", "reconcileTopups", "reconcileTransfers"
]))
check("Conciliação registra erro por entidade", "reconciliation_error" in financial and "markEntityError" in financial)
check("Config mantém webhook externo sem JWT", "[functions.asaas_webhook]\nverify_jwt = false" in config)
check("Config protege conciliação com JWT", "[functions.financial_reconciliation]\nverify_jwt = true" in config)

# Admin e scripts
check("Admin possui painel de integridade", "Integridade financeira" in admin_page)
check("Admin permite conciliação manual", "Reconciliar agora" in admin_page and "reconcileFinancial" in admin_service)
check("Admin mostra estado local e estado do gateway", "provider_status" in admin_page and "reconciliation_error" in admin_page)
check("Script publica todas as funções financeiras", all(name in deploy_script for name in [
    "pix_payment_gateway", "asaas_webhook", "asaas_gateway_admin", "financial_reconciliation",
    "create_payment_checkout", "driver_wallet", "driver_payout", "refund_payment",
]))
check("Script não tenta GET protegido sem autenticação", "functions/v1/financial_reconciliation\" -TimeoutSec" not in deploy_script)
check("Homologação cobre cliente, complementar e carteira", all(term in flow_script for term in ["Cliente criou cobrança Pix Asaas", "Cobrança complementar Pix criada", "Motorista criou regularização Pix Asaas"]))
check("Homologação testa idempotência nos três fluxos", all(term in flow_script for term in ["Idempotência do Pix da corrida", "Idempotência da cobrança complementar", "Idempotência da regularização da carteira"]))
check("Homologação possui estorno opcional explícito", "RefundTransactionId" in flow_script and "Estorno Asaas solicitado" in flow_script)
check("Homologação cobre estorno da regularização da carteira", "RefundWalletTopup" in flow_script and "Estorno da regularização conciliado" in flow_script)
check("Homologação valida reversão do crédito da carteira", "walletDebtAfterRefund" in flow_script and "topup_refund_without_ledger" in flow_script)
check("Homologação pode confirmar Pix Sandbox", "/v3/sandbox/payment/$PaymentId/confirm" in flow_script)
check("Homologação gera relatório JSON", "FINANCIAL_FLOW_10_46_6" in flow_script)
check("PowerShell 5.1 sem operador null-coalescing", "??" not in deploy_script and "??" not in flow_script)
check("PowerShell de homologação possui delimitadores balanceados", balanced(flow_script, "{", "}") and balanced(flow_script, "(", ")") and balanced(flow_script, "[", "]"))

# Imports locais das Edge Functions
for relative in [
    "supabase/functions/_shared/asaas_reconciliation.ts",
    "supabase/functions/_shared/asaas_webhook_queue.ts",
    "supabase/functions/_shared/driver_payout_refund.ts",
    "supabase/functions/asaas_webhook/index.ts",
    "supabase/functions/financial_reconciliation/index.ts",
    "supabase/functions/pix_payment_gateway/index.ts",
    "supabase/functions/driver_wallet/index.ts",
]:
    source = (ROOT / relative).read_text(encoding="utf-8")
    for target in re.findall(r"from\s+['\"](\.\.?/[^'\"]+)['\"]", source):
        resolved = (ROOT / relative).parent.joinpath(target).resolve()
        check(f"Import local resolvido: {relative} -> {target}", resolved.is_file(), str(resolved))

# Modelo de regressão de status (espelha effectiveTransactionStatus).
def effective(current: str, nxt: str) -> str:
    current = current.lower()
    nxt = nxt.lower()
    if not current:
        return nxt
    if current == "refunded":
        return "refunded"
    if current == "partially_refunded":
        return nxt if nxt in {"refunded", "charged_back"} else "partially_refunded"
    if current == "refund_pending":
        return nxt if nxt in {"refunded", "partially_refunded", "charged_back"} else "refund_pending"
    if current == "approved":
        return nxt if nxt in {"refund_pending", "refunded", "partially_refunded", "charged_back"} else "approved"
    if current == "charged_back":
        return "charged_back"
    return nxt or current

scenarios = {
    "pending -> approved": ("pending", "approved", "approved"),
    "approved não regride para pending": ("approved", "pending", "approved"),
    "approved -> refund_pending": ("approved", "refund_pending", "refund_pending"),
    "refund_pending não regride para approved": ("refund_pending", "approved", "refund_pending"),
    "partially_refunded não regride": ("partially_refunded", "pending", "partially_refunded"),
    "partially_refunded -> refunded": ("partially_refunded", "refunded", "refunded"),
    "refunded é terminal": ("refunded", "approved", "refunded"),
    "charged_back é terminal": ("charged_back", "approved", "charged_back"),
}
for name, (current, nxt, expected) in scenarios.items():
    check(f"Cenário: {name}", effective(current, nxt) == expected, f"obtido={effective(current, nxt)}")

# Sanidade simples de delimitadores para arquivos alterados.
for relative in [
    "supabase/functions/_shared/asaas.ts",
    "supabase/functions/_shared/asaas_reconciliation.ts",
    "supabase/functions/_shared/asaas_webhook_queue.ts",
    "supabase/functions/_shared/driver_payout_refund.ts",
    "supabase/functions/asaas_webhook/index.ts",
    "supabase/functions/financial_reconciliation/index.ts",
    "apps/admin_panel/src/views/finance/FinancePage.tsx",
    "apps/driver_app/lib/services/driver_wallet_service.dart",
]:
    source = (ROOT / relative).read_text(encoding="utf-8")
    check(f"Delimitadores básicos balanceados: {relative}", balanced(source, "{", "}") and balanced(source, "(", ")"))

report_dir = ROOT / "artifacts" / "validation"
report_dir.mkdir(parents=True, exist_ok=True)
report = {
    "version": "10.46.6",
    "validator": "structural_and_scenario",
    "ok": not FAILURES,
    "checks": CHECKS,
    "failures": FAILURES,
}
report_path = report_dir / "HOTFIX_10_46_6_STRUCTURAL_VALIDATION.json"
report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
sha = hashlib.sha256(report_path.read_bytes()).hexdigest()
(report_dir / "HOTFIX_10_46_6_STRUCTURAL_VALIDATION.sha256").write_text(
    f"{sha}  {report_path.name}\n", encoding="utf-8"
)
print(f"\nRelatório: {report_path}")
if FAILURES:
    print("\nFalhas:")
    for failure in FAILURES:
        print(f" - {failure}")
    sys.exit(1)
print(f"Validação concluída: {len(CHECKS)} verificações aprovadas.")
