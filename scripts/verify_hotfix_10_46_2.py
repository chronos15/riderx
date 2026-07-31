from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
CHECKS = {
    'supabase/functions/create_payment_checkout/index.ts': [
        "const VERSION = '10.46.2'",
        'function readableError(error: unknown)',
        'Não foi possível processar a cobrança complementar.',
        'backend_version: VERSION',
    ],
    'supabase/functions/asaas_gateway_admin/index.ts': [
        "const VERSION = '10.46.2'",
        'Não foi possível validar a configuração do Asaas.',
        'RiderX Asaas Admin',
    ],
    'apps/client_app/lib/services/ride_service.dart': [
        '_isOpaqueObjectError',
        '_fallbackWithBackendVersion',
        "normalized.contains('[object object]')",
    ],
    'apps/admin_panel/src/components/Sidebar.tsx': [
        "view: 'payments'",
        'Pagamentos e Asaas',
    ],
    'apps/admin_panel/src/types/admin.ts': ["| 'payments'"],
    'apps/admin_panel/src/App.tsx': [
        "case 'payments'",
        'initialTab="payments"',
    ],
    'apps/admin_panel/src/views/settings/OperationsSettings.tsx': [
        "'payments'",
        'Status do gateway Asaas',
        'Validar conexão',
        'Habilitar Asaas Pix',
        'Publicar pagamentos',
    ],
    'apps/admin_panel/src/services/adminService.ts': [
        'readableServiceError',
        "async asaasHealth()",
    ],
    'apps/admin_panel/src/styles.css': ['gateway-check-button'],
    'executar_hotfix_10_46_2.ps1': ['create_payment_checkout', 'asaas_gateway_admin', '10.46.2'],
}

failed = []
for relative, needles in CHECKS.items():
    path = ROOT / relative
    if not path.exists():
        failed.append(f'{relative}: arquivo ausente')
        continue
    text = path.read_text(encoding='utf-8')
    for needle in needles:
        if needle not in text:
            failed.append(f'{relative}: conteúdo ausente: {needle}')

if failed:
    print('[FAIL] Hotfix 10.46.2 inválido:')
    for item in failed:
        print(f' - {item}')
    sys.exit(1)

print('[OK] Hotfix 10.46.2 validado estruturalmente.')
print(f'[OK] {len(CHECKS)} arquivos verificados.')
