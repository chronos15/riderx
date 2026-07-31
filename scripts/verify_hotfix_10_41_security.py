#!/usr/bin/env python3
from __future__ import annotations

from pathlib import Path
import hashlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
RELEASE_MODE = '--release' in sys.argv
MIGRATION = ROOT / 'supabase/migrations/039_stage10_41_security_hardening_compatibility.sql'
DRIVER_SERVICE = ROOT / 'apps/driver_app/lib/services/driver_service.dart'
DRIVER_CONTROLLER = ROOT / 'apps/driver_app/lib/controllers/driver_controller.dart'
DRIVER_HOME = ROOT / 'apps/driver_app/lib/views/home/driver_operation_page.dart'
ADMIN_SERVICE = ROOT / 'apps/admin_panel/src/services/adminService.ts'
ADMIN_DRIVER_SERVICE = ROOT / 'apps/admin_panel/src/services/driverService.ts'
PRESERVED = ROOT / 'artifacts/validation/HOTFIX_10_41_PRESERVED_FILES.sha256'

checks: list[tuple[str, bool, str]] = []

def check(label: str, condition: bool, detail: str = '') -> None:
    checks.append((label, bool(condition), detail))

required = [MIGRATION, DRIVER_SERVICE, DRIVER_CONTROLLER, DRIVER_HOME, ADMIN_SERVICE, ADMIN_DRIVER_SERVICE, PRESERVED]
for path in required:
    check(f'arquivo presente: {path.relative_to(ROOT)}', path.is_file())

migration = MIGRATION.read_text(encoding='utf-8') if MIGRATION.is_file() else ''
driver_service = DRIVER_SERVICE.read_text(encoding='utf-8') if DRIVER_SERVICE.is_file() else ''
driver_controller = DRIVER_CONTROLLER.read_text(encoding='utf-8') if DRIVER_CONTROLLER.is_file() else ''
driver_home = DRIVER_HOME.read_text(encoding='utf-8') if DRIVER_HOME.is_file() else ''
admin_service = ADMIN_SERVICE.read_text(encoding='utf-8') if ADMIN_SERVICE.is_file() else ''
admin_driver_service = ADMIN_DRIVER_SERVICE.read_text(encoding='utf-8') if ADMIN_DRIVER_SERVICE.is_file() else ''

def balanced(text: str) -> bool:
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    text = re.sub(r"'''(?:.|\n)*?'''", "''", text)
    text = re.sub(r'"""(?:.|\n)*?"""', '""', text)
    text = re.sub(r"'(?:\\.|[^'\\])*'", "''", text)
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    pairs = {')': '(', ']': '[', '}': '{'}
    stack: list[str] = []
    for char in text:
        if char in '([{':
            stack.append(char)
        elif char in pairs:
            if not stack or stack.pop() != pairs[char]:
                return False
    return not stack

for token in [
    'create or replace function public.protect_profile_sensitive_fields()',
    'create or replace function public.protect_driver_insert()',
    'create or replace function public.protect_driver_sensitive_fields()',
    'create or replace function public.mark_driver_identity_review_pending()',
    'create or replace function public.protect_vehicle_review_fields()',
    'create or replace function public.protect_document_review_fields()',
    'create or replace function public.admin_review_vehicle_rpc(',
    'create or replace function public.admin_review_document_rpc(',
    'create or replace function public.admin_set_user_role_rpc(',
    "when v_app_role = 'admin' then 'admin'",
    "when v_requested_role = 'driver' then 'driver'",
    'if not coalesce(v_allow_test_mode, false) then',
    "notify pgrst, 'reload schema';",
]:
    check(f'migration contém: {token}', token in migration)

check('signup não confia em role=admin do user_metadata', "v_requested_role = 'admin'" not in migration)
check('modo teste depende de allow_test_mode', "from public.platform_operation_settings" in migration and 'v_allow_test_mode' in migration)
check('documento terms exige RPC oficial', 'O aceite dos termos deve usar a RPC oficial.' in migration)
check('perfil do motorista não atualiza role diretamente', ".update({'role': 'driver'})" not in driver_service)
check('dados pessoais não enviam role', "'role': 'driver'" not in driver_service)
check('fallback de motorista só aceita perfil role=driver', "profile['role']?.toString() != 'driver'" in driver_service)
check('UI possui getter allowTestMode', 'bool get allowTestMode' in driver_controller)
check('identidade alterada reabre análise do motorista', 'trg_driver_identity_review_pending' in migration)
check('botão de teste está condicionado', 'if (controller.allowTestMode)' in driver_home)
check('admin revisa veículo por RPC', "supabase.rpc('admin_review_vehicle_rpc'" in admin_service)
check('admin revisa documento por RPC', "supabase.rpc('admin_review_document_rpc'" in admin_service)
check('serviço legado de aprovação usa RPC', "supabase.rpc('admin_review_driver_rpc'" in admin_driver_service)
check('delimitadores do DriverService estão balanceados', balanced(driver_service))
check('delimitadores do DriverController estão balanceados', balanced(driver_controller))
check('delimitadores da Home Driver estão balanceados', balanced(driver_home))
check('delimitadores do AdminService estão balanceados', balanced(admin_service))
check('delimitadores do DriverService Admin estão balanceados', balanced(admin_driver_service))
driver_pubspec = (ROOT / 'apps/driver_app/pubspec.yaml').read_text(encoding='utf-8')
driver_version = re.search(r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$', driver_pubspec, re.M)
check(
    'versão Driver mantém ou supera 1.0.41+57',
    driver_version is not None and tuple(map(int, driver_version.groups())) >= (1, 0, 41, 57),
)
admin_package = (ROOT / 'apps/admin_panel/package.json').read_text(encoding='utf-8')
admin_version = re.search(r'"version"\s*:\s*"(\d+)\.(\d+)\.(\d+)"', admin_package)
check(
    'versão Admin mantém ou supera 1.0.3',
    admin_version is not None and tuple(map(int, admin_version.groups())) >= (1, 0, 3),
)

# Validação estrutural simples de SQL: blocos $$ e delimitadores fora de strings/comentários.
check('quantidade de delimitadores $$ é par', migration.count('$$') % 2 == 0, str(migration.count('$$')))
check('migration termina com reload de schema', migration.rstrip().endswith("notify pgrst, 'reload schema';"))

# Em validação de release, confirma que nenhum arquivo fora do escopo planejado
# foi alterado depois da geração do pacote. No CI normal essa trava é ignorada
# para permitir a evolução legítima do projeto.
missing_hashes: list[str] = []
changed_hashes: list[str] = []
if RELEASE_MODE and PRESERVED.is_file():
    for line in PRESERVED.read_text(encoding='utf-8').splitlines():
        if not line.strip():
            continue
        expected, rel = line.split('  ', 1)
        path = ROOT / rel
        if not path.is_file():
            missing_hashes.append(rel)
            continue
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != expected:
            changed_hashes.append(rel)
check(
    'integridade dos arquivos preservados' if RELEASE_MODE else 'modo CI permite evolução dos arquivos preservados',
    (not missing_hashes and not changed_hashes) if RELEASE_MODE else True,
    f'ausentes={missing_hashes[:5]} alterados={changed_hashes[:5]}',
)

# Regressões do hotfix anterior que não dependem do baseline externo.
previous = subprocess.run(
    [sys.executable, str(ROOT / 'scripts/verify_hotfix_10_40_38.py')],
    cwd=ROOT,
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)
check('verificador 10.40.38 continua passando', previous.returncode == 0 and '15/15 checks passed' in previous.stdout,
      previous.stdout[-1000:])

failed = [(label, detail) for label, ok, detail in checks if not ok]
for index, (label, ok, detail) in enumerate(checks, 1):
    suffix = f' — {detail}' if detail and not ok else ''
    print(f'[{"OK" if ok else "FAIL"}] {index:02d} - {label}{suffix}')
print(f'\nResultado: {len(checks)-len(failed)}/{len(checks)} verificações aprovadas.')
if failed:
    sys.exit(1)
