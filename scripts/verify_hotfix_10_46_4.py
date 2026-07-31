from __future__ import annotations

from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]

CHECKS: list[tuple[str, Path, tuple[str, ...]]] = [
    (
        "RPC transacional CPF/CNPJ do motorista",
        ROOT / "supabase/migrations/043_hotfix_10_46_4_driver_tax_document_wallet.sql",
        (
            "update_my_driver_personal_data_rpc",
            "is_valid_tax_document",
            "tax_document = coalesce",
            "document_number = v_document",
            "grant execute",
        ),
    ),
    (
        "Carteira usa documento do perfil ou cadastro do motorista",
        ROOT / "supabase/functions/driver_wallet/index.ts",
        (
            "const VERSION = '10.46.4'",
            "approval_status,document_number",
            "profileDocument || driverDocument",
            "driver_tax_document_required",
            "is_valid_tax_document",
        ),
    ),
    (
        "Cliente Asaas existente recebe CPF/CNPJ",
        ROOT / "supabase/functions/_shared/asaas.ts",
        (
            "RiderX/10.46.4",
            "synchronizeCustomer",
            "method: 'PUT'",
            "cpfCnpj: document",
            "Cadastre um CPF ou CNPJ válido antes de gerar a cobrança",
        ),
    ),
    (
        "Formulário Driver mascara CPF e CNPJ",
        ROOT / "apps/driver_app/lib/views/home/driver_profile_edit_page.dart",
        (
            "_CpfCnpjInputFormatter",
            "CPF ou CNPJ",
            "_isValidCpf",
            "_isValidCnpj",
            "taxDocument",
        ),
    ),
    (
        "App Driver salva pela RPC segura",
        ROOT / "apps/driver_app/lib/services/driver_service.dart",
        (
            "update_my_driver_personal_data_rpc",
            "p_document",
            "p_birth_date",
        ),
    ),
    (
        "Mensagens estruturadas da carteira",
        ROOT / "apps/driver_app/lib/services/driver_wallet_service.dart",
        (
            "_extractError",
            "error_description",
            "[object Object]",
        ),
    ),
    (
        "Publicação completa 10.46.4",
        ROOT / "executar_hotfix_10_46_4.ps1",
        (
            "043_hotfix_10_46_4_driver_tax_document_wallet.sql",
            "'driver_wallet'",
            "'pix_payment_gateway'",
            "'asaas_webhook'",
            "backend 10.46.4",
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
print("[OK] Hotfix 10.46.4 validado estruturalmente.")
