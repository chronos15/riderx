from __future__ import annotations

from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]

CHECKS: list[tuple[str, Path, tuple[str, ...]]] = [
    (
        "Migration de CPF/CNPJ por papel",
        ROOT / "supabase/migrations/044_hotfix_10_46_5_payment_reference_tax_document_scope.sql",
        (
            "drop index if exists public.uq_profiles_tax_document",
            "on public.profiles(role, tax_document)",
            "update_my_driver_personal_data_rpc",
            "Este CPF/CNPJ já está vinculado a outra conta de motorista",
        ),
    ),
    (
        "Referência obrigatória de pagamento protegida no banco",
        ROOT / "supabase/migrations/044_hotfix_10_46_5_payment_reference_tax_document_scope.sql",
        (
            "ensure_payment_transaction_references",
            "new.external_reference := v_reference",
            "new.provider_external_reference := coalesce",
            "trg_payment_transaction_references_insert",
        ),
    ),
    (
        "Pix Asaas grava referência legada e nova",
        ROOT / "supabase/functions/pix_payment_gateway/index.ts",
        (
            "const VERSION = '10.46.5'",
            "external_reference: externalReference",
            "provider_external_reference: externalReference",
            "idempotency_key: `asaas:${externalReference}`",
        ),
    ),
    (
        "Carteira não bloqueia por conflito entre papéis",
        ROOT / "supabase/functions/driver_wallet/index.ts",
        (
            "const VERSION = '10.46.5'",
            "String(backfill.error.code ?? '') === '23505'",
            "usando documento do motorista sem bloquear a carteira",
        ),
    ),
    (
        "Cliente Asaas não é apropriado por outra conta RiderX",
        ROOT / "supabase/functions/_shared/asaas.ts",
        (
            "RiderX/10.46.5",
            "provider_customer_id', candidateId",
            "String(linked.data.user_id) === user.id",
            "O Asaas aceita clientes duplicados",
        ),
    ),
    (
        "Publicação completa 10.46.5",
        ROOT / "executar_hotfix_10_46_5.ps1",
        (
            "044_hotfix_10_46_5_payment_reference_tax_document_scope.sql",
            "'pix_payment_gateway'",
            "'driver_wallet'",
            "'asaas_webhook'",
            "backend 10.46.5",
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
print("[OK] Hotfix 10.46.5 validado estruturalmente.")
