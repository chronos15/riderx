#!/usr/bin/env python3
"""Valida a infraestrutura de regressão da Etapa 10.43 sem executar banco destrutivo."""
from __future__ import annotations
import argparse
import hashlib
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--enforce-functional-baseline', action='store_true')
parser.add_argument('--report', default='artifacts/regression/VALIDATION_RESULT.json')
args = parser.parse_args()
oks: list[tuple[str, str]] = []
warnings: list[tuple[str, str]] = []
failures: list[tuple[str, str]] = []

def check(label: str, condition: bool, detail: str = '') -> None:
    (oks if condition else failures).append((label, detail))

def warn(label: str, detail: str = '') -> None:
    warnings.append((label, detail))

def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding='utf-8', errors='ignore')

required = [
    'tests/regression/README.md',
    'tests/regression/.env.example',
    'tests/regression/lib/env.mjs',
    'tests/regression/lib/supabase_http.mjs',
    'tests/regression/lib/test_context.mjs',
    'tests/regression/contracts/security_contract.test.mjs',
    'tests/regression/contracts/ride_contract.test.mjs',
    'tests/regression/contracts/payment_contract.test.mjs',
    'tests/regression/contracts/route_change_contract.test.mjs',
    'tests/regression/e2e/security_rls.e2e.test.mjs',
    'tests/regression/e2e/ride_lifecycle.e2e.test.mjs',
    'tests/regression/e2e/scheduled_ride.e2e.test.mjs',
    'apps/client_app/test/regression/ride_state_regression_test.dart',
    'apps/driver_app/test/regression/driver_ride_state_regression_test.dart',
    'scripts/run_regression_10_43.ps1',
    'scripts/run_regression_10_43.sh',
    'scripts/verify_stage_10_43.py',
    '.github/workflows/riderx-regression.yml',
    'artifacts/regression/STAGE_10_43_FUNCTIONAL_BASELINE.sha256',
    'README_ETAPA_10_43_REGRESSION.md',
    'README_APLICAR_PACOTE_SIMPLIFICADO_10_43.md',
    'CHECKLIST_ETAPA_10_43.md',
    'ETAPA_10_43_APPLIED.txt',
]
for rel in required:
    check(f'arquivo obrigatório: {rel}', (ROOT / rel).is_file())

ps = read('scripts/run_regression_10_43.ps1')
sh = read('scripts/run_regression_10_43.sh')
env = read('tests/regression/lib/env.mjs')
ctx = read('tests/regression/lib/test_context.mjs')
workflow = read('.github/workflows/riderx-regression.yml')

check('PowerShell possui modos contracts/local/remote/all', "ValidateSet('contracts', 'local', 'remote', 'all')" in ps)
check('PowerShell executa reset local', 'supabase db reset' in ps)
check('PowerShell grava LAST_RUN', 'LAST_RUN.json' in ps)
check('PowerShell respeita lockfile Flutter', '--enforce-lockfile' in ps and 'flutter test --no-pub' in ps)
check('Shell respeita lockfile Flutter', '--enforce-lockfile' in sh and 'flutter test --no-pub' in sh)
check('Shell não mascara falha de npm ci', 'if [[ -f package-lock.json ]]; then npm ci; else npm install; fi' in sh)
check('Shell usa modo estrito', 'set -euo pipefail' in sh)
check('alvo remoto exige confirmação destrutiva', 'RIDERX_E2E_CONFIRM_DESTRUCTIVE' in env)
check('alvo remoto exige marcador', 'RIDERX_E2E_PROJECT_MARKER' in env)
check('produção é recusada pelo marcador', bool(re.search(r'prod\|production\|live', env)))
check('contexto usa prefixo e2e', 'e2e_' in ctx)
check('cleanup remove usuários de teste', 'adminDeleteUser' in ctx)
check('workflow usa Supabase local', 'supabase start' in workflow and 'supabase db reset' in workflow)
check('workflow fixa Supabase CLI', 'supabase/setup-cli@v3' in workflow and 'version: 2.84.2' in workflow)
check('workflow roda contratos', 'tests/regression/contracts' in workflow)
check('workflow roda E2E', 'tests/regression/e2e' in workflow)

for rel in [
    'tests/regression/contracts/security_contract.test.mjs',
    'tests/regression/contracts/ride_contract.test.mjs',
    'tests/regression/contracts/payment_contract.test.mjs',
    'tests/regression/contracts/route_change_contract.test.mjs',
]:
    check(f'{rel} usa node:test', "from 'node:test'" in read(rel))

for rel in [
    'tests/regression/e2e/security_rls.e2e.test.mjs',
    'tests/regression/e2e/ride_lifecycle.e2e.test.mjs',
    'tests/regression/e2e/scheduled_ride.e2e.test.mjs',
]:
    text = read(rel)
    check(f'{rel} é opt-in', "RIDERX_RUN_E2E === 'true'" in text)
    check(f'{rel} possui cleanup', 'ctx.cleanup()' in text)

baseline = ROOT / 'artifacts/regression/STAGE_10_43_FUNCTIONAL_BASELINE.sha256'
if args.enforce_functional_baseline and (ROOT / 'ETAPA_10_45_APPLIED.txt').is_file():
    result = subprocess.run(
        [sys.executable, str(ROOT / 'scripts/verify_stage_10_45.py'), '--enforce-preserved'],
        cwd=ROOT,
    )
    check('baseline funcional delegado à Etapa 10.45', result.returncode == 0)
elif args.enforce_functional_baseline and (ROOT / 'ETAPA_10_44_APPLIED.txt').is_file():
    evolved = subprocess.run(
        [sys.executable, str(ROOT / 'scripts/verify_stage_10_44.py'), '--enforce-preserved'],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    check('baseline funcional evoluído para Etapa 10.44', evolved.returncode == 0,
          evolved.stdout[-1600:])
elif args.enforce_functional_baseline:
    missing: list[str] = []
    changed: list[str] = []
    for line in baseline.read_text(encoding='utf-8').splitlines() if baseline.is_file() else []:
        if not line.strip():
            continue
        expected, rel = line.split('  ', 1)
        target = ROOT / rel
        if not target.is_file():
            missing.append(rel)
        elif hashlib.sha256(target.read_bytes()).hexdigest() != expected:
            changed.append(rel)
    check('código funcional preservado integralmente', not missing and not changed,
          f'ausentes={missing[:5]} alterados={changed[:5]}')
else:
    warn('baseline funcional não aplicado', 'use --enforce-functional-baseline')

node = subprocess.run(
    ['node', '--test', '--test-reporter=spec',
     *[str(p) for p in sorted((ROOT / 'tests/regression/contracts').glob('*.test.mjs'))]],
    cwd=ROOT,
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)
check('22 testes de contrato passam', node.returncode == 0 and 'fail 0' in node.stdout, node.stdout[-2000:])

for label, script, needle in [
    ('Release Candidate 10.42 continua válido', 'scripts/verify_release_candidate_10_42.py', 'Resultado:'),
    ('Segurança 10.41 continua válida', 'scripts/verify_hotfix_10_41_security.py', 'verificações aprovadas'),
]:
    result = subprocess.run([sys.executable, str(ROOT / script)], cwd=ROOT,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    check(label, result.returncode == 0 and needle in result.stdout, result.stdout[-1600:])

report = {
    'stage': '10.43',
    'generatedAt': datetime.now(timezone.utc).isoformat(),
    'functionalBaselineEnforced': args.enforce_functional_baseline,
    'ok': [label for label, _ in oks],
    'warnings': [{'label': label, 'detail': detail} for label, detail in warnings],
    'failures': [{'label': label, 'detail': detail} for label, detail in failures],
}
report_path = ROOT / args.report
report_path.parent.mkdir(parents=True, exist_ok=True)
report_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')

for index, (label, detail) in enumerate(oks, 1):
    print(f'[OK] {index:02d} - {label}')
for label, detail in warnings:
    print(f'[WARN] {label}' + (f' — {detail}' if detail else ''))
for label, detail in failures:
    print(f'[FAIL] {label}' + (f' — {detail}' if detail else ''))
print(f'\nResultado: {len(oks)} aprovadas, {len(warnings)} avisos, {len(failures)} falhas.')
raise SystemExit(1 if failures else 0)
