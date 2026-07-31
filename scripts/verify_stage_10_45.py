#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, subprocess
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--enforce-preserved', action='store_true')
parser.add_argument('--report', default='artifacts/financial_reconciliation/VALIDATION_RESULT.json')
args = parser.parse_args()
oks=[]; warnings=[]; failures=[]
def check(label, condition, detail=''): (oks if condition else failures).append((label, detail))
def warn(label, detail=''): warnings.append((label, detail))
def read(rel): return (ROOT/rel).read_text(encoding='utf-8', errors='ignore')

required = [
  'supabase/migrations/040_stage10_45_driver_wallet_reconciliation.sql',
  'supabase/functions/driver_wallet/index.ts',
  'supabase/functions/driver_wallet_return/index.ts',
  'apps/driver_app/lib/services/driver_wallet_service.dart',
  'apps/driver_app/lib/views/home/driver_wallet_page.dart',
  'tests/regression/contracts/wallet_reconciliation_contract.test.mjs',
  'tests/regression/e2e/driver_wallet.e2e.test.mjs',
  'scripts/run_financial_reconciliation_10_45.ps1',
  'scripts/run_financial_reconciliation_10_45.sh',
  'scripts/deploy_stage_10_45.ps1',
  'scripts/deploy_stage_10_45.sh',
  '.github/workflows/riderx-financial-reconciliation.yml',
  'supabase/snippets/040_stage10_45_post_deploy_checks.sql',
  'artifacts/financial_reconciliation/STAGE_10_45_PRESERVED_FILES.sha256',
  'README_ETAPA_10_45_CONCILIACAO_CARTEIRA.md',
  'README_APLICAR_PACOTE_SIMPLIFICADO_10_45.md',
  'README_PROJETO_COMPLETO_10_45.md',
  'CHECKLIST_ETAPA_10_45.md',
  'ETAPA_10_45_APPLIED.txt',
]
for rel in required: check(f'arquivo obrigatório: {rel}', (ROOT/rel).is_file())

migration=read('supabase/migrations/040_stage10_45_driver_wallet_reconciliation.sql')
connect=read('supabase/functions/_shared/stripe_connect.ts')
wallet_fn=read('supabase/functions/driver_wallet/index.ts')
webhook=read('supabase/functions/stripe_payment_webhook/index.ts')
driver_page=read('apps/driver_app/lib/views/home/driver_wallet_page.dart')
earnings=read('apps/driver_app/lib/views/home/earnings_page.dart')
admin_finance=read('apps/admin_panel/src/views/finance/FinancePage.tsx')
admin_settings=read('apps/admin_panel/src/views/settings/OperationsSettings.tsx')
admin_service=read('apps/admin_panel/src/services/adminService.ts')

checks = [
 ('RLS nas três tabelas da carteira', all(f'alter table public.{t} enable row level security' in migration for t in ['driver_wallets','driver_wallet_entries','driver_wallet_topups'])),
 ('razão possui chave idempotente única', 'source_key text not null unique' in migration),
 ('taxa física usa saldo negativo', '-abs(new.platform_fee)' in migration and "'physical_platform_fee'" in migration),
 ('taxa física exige conclusão e pagamento', "new.status = 'completed'" in migration and "new.payment_status = 'paid'" in migration),
 ('taxa física possui corte de ativação não retroativo', 'driver_wallet_activated_at' in migration and 'v_accounting_time >= v_activated_at' in migration),
 ('carteira nasce desativada para rollout seguro', 'driver_wallet_enabled boolean not null default false' in migration),
 ('wallet desligada não lança taxa física', 'if v_enabled' in migration and 'driver_wallet_enabled' in migration),
 ('limites possuem aviso, bloqueio e recuperação', all(x in migration for x in ["'warning'","'blocked'","'recovery_only'"])),
 ('recuperação automática exige Stripe habilitada', 'driver_wallet_auto_recovery' in migration and 'a.transfers_enabled' in migration),
 ('toda corrida digital compensa dívida quando a carteira está ativa', 'Toda corrida digital deve compensar a dívida' in migration and "if coalesce(v_settings.driver_wallet_enabled, false) then" in migration),
 ('consulta não gera evento Realtime sem mudança de estado', 'Evita escrita e eventos Realtime' in migration and 'if v_wallet.status is distinct from v_status' in migration),
 ('mudança de limites atualiza estados sem cobrança retroativa', 'refresh_driver_wallets_after_settings_change' in migration and 'sem criar lançamentos retroativos' in migration),
 ('motorista bloqueado fica offline', 'set is_online = false' in migration),
 ('recuperação aceita somente digital pré-pago', "rr.payment_channel = 'online'" in migration and "rr.payment_timing = 'prepaid'" in migration),
 ('repasse digital aplica retenção antes da Stripe', 'apply_driver_wallet_recovery_rpc' in connect and 'net_amount' in connect),
 ('RPC de retenção valida corrida digital e valor bruto', 'A compensação da carteira exige corrida digital concluída e paga' in migration and 'O valor bruto diverge do ganho registrado' in migration),
 ('compensação concorrente é serializada por corrida', 'pg_advisory_xact_lock' in migration and "inserted.error.code" in connect),
 ('repasse líquido pode ser wallet_settled', 'wallet_settled' in connect),
 ('estorno recompõe retenção da carteira', 'reverse_driver_wallet_recovery_rpc' in connect),
 ('Pix e boleto possuem idempotência Stripe', 'driver-wallet-pix-${topup.id}' in wallet_fn and 'driver-wallet-boleto-${topup.id}' in wallet_fn),
 ('limites mínimos Stripe são validados por método', "v_method = 'boleto' then 5.00 else 0.50" in migration and 'v_max_amount := greatest(v_debt, v_provider_min)' in migration),
 ('idempotência de topup não cruza contas de motorista', 'v_topup.driver_id <> v_driver.id or v_topup.user_id <> auth.uid()' in migration),
 ('webhook concilia regularização', 'applyDriverWalletTopup' in webhook and 'settle_driver_wallet_topup_rpc' in webhook),
 ('respostas Stripe armazenam somente dados financeiros mínimos', 'payment_method_types: intent.payment_method_types' in wallet_fn and 'raw_response: {' in webhook),
 ('app Motorista exibe saldo e recuperação', 'Carteira da plataforma' in driver_page and 'Recuperação por corridas digitais' in driver_page),
 ('ganhos preserva Stripe Connect e adiciona carteira', 'StripeConnectPage' in earnings and 'DriverWalletPage' in earnings),
 ('carteira fica invisível no Motorista enquanto desativada', "wallet['enabled'] == true" in earnings and "data['enabled'] != true" in driver_page),
 ('Admin exibe carteiras e regularizações', 'Carteiras dos motoristas' in admin_finance and 'Regularizações por Pix e boleto' in admin_finance),
 ('Admin permite ajuste auditado por RPC', 'admin_adjust_driver_wallet_rpc' in admin_service and 'Ajustar saldo' in admin_finance),
 ('Admin configura limites e métodos', 'driver_wallet_negative_limit' in admin_settings and 'driver_wallet_boleto_enabled' in admin_settings),
 ('deploy publica funções com política JWT correta', '--no-verify-jwt' in read('scripts/deploy_stage_10_45.ps1') and "'driver_wallet'" in read('scripts/deploy_stage_10_45.ps1')),
 ('deploy valida antes de publicar', 'verify_stage_10_45.py --enforce-preserved' in read('scripts/deploy_stage_10_45.ps1')),
 ('E2E cobre taxa, bloqueio e liquidação idempotente', 'physical_platform_fee' in read('tests/regression/e2e/driver_wallet.e2e.test.mjs') and 'settle_driver_wallet_topup_rpc' in read('tests/regression/e2e/driver_wallet.e2e.test.mjs')), 
 ('Motorista versionado 1.0.45+60', 'version: 1.0.45+60' in read('apps/driver_app/pubspec.yaml')),
 ('Admin versionado 1.0.5', '"version": "1.0.5"' in read('apps/admin_panel/package.json')),
 ('Cliente permanece 1.0.44+47', 'version: 1.0.44+47' in read('apps/client_app/pubspec.yaml')),
]
for label, condition in checks: check(label, condition)

manifest=ROOT/'artifacts/financial_reconciliation/STAGE_10_45_PRESERVED_FILES.sha256'
if args.enforce_preserved:
  missing=[]; changed=[]
  for line in manifest.read_text(encoding='utf-8').splitlines() if manifest.is_file() else []:
    if not line.strip(): continue
    expected, rel=line.split('  ',1); target=ROOT/rel
    if not target.is_file(): missing.append(rel)
    elif hashlib.sha256(target.read_bytes()).hexdigest()!=expected: changed.append(rel)
  check('arquivos fora do escopo preservados', not missing and not changed, f'ausentes={missing[:5]} alterados={changed[:5]}')
else: warn('manifesto de preservação não aplicado', 'use --enforce-preserved')

contracts=sorted((ROOT/'tests/regression/contracts').glob('*.test.mjs'))
result=subprocess.run(['node','--test','--test-reporter=spec',*[str(x) for x in contracts]],cwd=ROOT,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
check('contratos de regressão aprovados', result.returncode==0 and 'fail 0' in result.stdout, result.stdout[-1800:])

report={'stage':'10.45','generatedAt':datetime.now(timezone.utc).isoformat(),'preservedEnforced':args.enforce_preserved,'ok':[x for x,_ in oks],'warnings':[{'label':x,'detail':d} for x,d in warnings],'failures':[{'label':x,'detail':d} for x,d in failures]}
out=ROOT/args.report; out.parent.mkdir(parents=True,exist_ok=True); out.write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
for i,(label,_) in enumerate(oks,1): print(f'[OK] {i:02d} - {label}')
for label,detail in warnings: print(f'[WARN] {label}' + (f' — {detail}' if detail else ''))
for label,detail in failures: print(f'[FAIL] {label}' + (f' — {detail}' if detail else ''))
print(f'\nResultado: {len(oks)} aprovadas, {len(warnings)} avisos, {len(failures)} falhas.')
raise SystemExit(1 if failures else 0)
