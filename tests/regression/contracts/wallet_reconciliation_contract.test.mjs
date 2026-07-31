import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');
const migration = read('supabase/migrations/040_stage10_45_driver_wallet_reconciliation.sql');
const connect = read('supabase/functions/_shared/stripe_connect.ts');
const walletFunction = read('supabase/functions/driver_wallet/index.ts');
const webhook = read('supabase/functions/stripe_payment_webhook/index.ts');

test('carteira usa razão imutável e saldo assinado', () => {
  assert.match(migration, /create table if not exists public\.driver_wallets/i);
  assert.match(migration, /create table if not exists public\.driver_wallet_entries/i);
  assert.match(migration, /balance numeric\(12,2\).*default 0/i);
  assert.match(migration, /source_key text not null unique/i);
  assert.match(migration, /revoke insert, update, delete on public\.driver_wallet_entries/i);
});

test('corrida física lança uma única taxa da plataforma', () => {
  assert.match(migration, /payment_channel = 'physical'/i);
  assert.match(migration, /payment_status = 'paid'/i);
  assert.match(migration, /-abs\(new\.platform_fee\)/i);
  assert.match(migration, /ride:' \|\| new\.id::text \|\| ':physical-platform-fee'/i);
  assert.match(migration, /driver_wallet_activated_at/i);
  assert.match(migration, /v_accounting_time >= v_activated_at/i);
});

test('carteira inicia desligada e não altera o fluxo existente antes da ativação', () => {
  assert.match(migration, /driver_wallet_enabled boolean not null default false/i);
  assert.match(migration, /if v_enabled.*physical_platform_fee/is);
});

test('corrida digital compensa dívida antes do repasse', () => {
  assert.match(connect, /apply_driver_wallet_recovery_rpc/i);
  assert.match(connect, /gross_amount/i);
  assert.match(connect, /debt_recovered_amount/i);
  assert.match(connect, /amount = Math\.max\(0, Number\(recoveryResult\.data\?\.net_amount/i);
  assert.match(connect, /wallet_settled/i);
  assert.match(migration, /Toda corrida digital deve compensar a dívida/i);
  assert.match(migration, /if coalesce\(v_settings\.driver_wallet_enabled, false\) then\s+v_recovered := least\(v_gross, v_debt\)/is);
  assert.match(migration, /compensação da carteira exige corrida digital concluída e paga/i);
  assert.match(migration, /valor bruto diverge do ganho registrado/i);
});

test('estorno recompõe somente a retenção efetivamente usada', () => {
  assert.match(connect, /debt_recovery_reversed_amount/i);
  assert.match(connect, /reverse_driver_wallet_recovery_rpc/i);
  assert.match(migration, /digital_recovery_reversal/i);
  assert.match(migration, /least\(v_remaining/i);
});

test('limites suspendem ou restringem o motorista sem apagar preferências', () => {
  assert.match(migration, /status in \('normal','warning','blocked','recovery_only'\)/i);
  assert.match(migration, /update public\.drivers\s+set is_online = false/is);
  assert.match(migration, /driver_accepts_payment_option/i);
  assert.match(migration, /payment_channel = 'online'.*payment_timing = 'prepaid'/is);
  assert.match(migration, /driver_wallet_auto_recovery/i);
});

test('regularização Pix e boleto é idempotente e conciliada por webhook', () => {
  assert.match(walletFunction, /driver-wallet-pix-\$\{topup\.id\}/i);
  assert.match(walletFunction, /driver-wallet-boleto-\$\{topup\.id\}/i);
  assert.match(walletFunction, /payment_method_types\[0\].*pix/i);
  assert.match(walletFunction, /payment_method_types\[0\].*boleto/i);
  assert.match(migration, /idempotency_key text not null unique/i);
  assert.match(migration, /v_provider_min := case when v_method = 'boleto' then 5\.00 else 0\.50 end/i);
  assert.match(migration, /v_max_amount := greatest\(v_debt, v_provider_min\)/i);
  assert.match(webhook, /applyDriverWalletTopup/i);
  assert.match(webhook, /settle_driver_wallet_topup_rpc/i);
  assert.match(migration, /source_key = 'driver-wallet-topup:' \|\| v_topup\.id::text/i);
  assert.doesNotMatch(migration, /if v_topup\.status = 'paid' then\s+return jsonb_build_object\('topup'/i);
  assert.match(migration, /v_topup\.driver_id <> v_driver\.id or v_topup\.user_id <> auth\.uid\(\)/i);
  assert.match(walletFunction, /raw_response: _rawResponse/i);
});

test('cliente não recebe dependência da carteira do motorista', () => {
  const clientFiles = [
    'apps/client_app/lib/controllers/ride_controller.dart',
    'apps/client_app/lib/services/ride_service.dart',
  ].map(read).join('\n');
  assert.doesNotMatch(clientFiles, /driver_wallet/i);
});


test('alteração de limites atualiza estados sem lançar cobrança retroativa', () => {
  assert.match(migration, /refresh_driver_wallets_after_settings_change/i);
  assert.match(migration, /after update of\s+driver_wallet_enabled,\s+driver_wallet_warning_limit,\s+driver_wallet_negative_limit/is);
  const functionStart = migration.indexOf('create or replace function public.refresh_driver_wallets_after_settings_change()');
  const functionEnd = migration.indexOf('create or replace function public.post_driver_wallet_entry_internal', functionStart);
  const body = migration.slice(functionStart, functionEnd);
  assert.ok(functionStart >= 0 && functionEnd > functionStart);
  assert.doesNotMatch(body, /post_driver_wallet_entry_internal/i);
});

test('deploy valida primeiro e mantém endpoints públicos explícitos', () => {
  const deploy = read('scripts/deploy_stage_10_45.ps1');
  assert.match(deploy, /verify_stage_10_45\.py --enforce-preserved/i);
  assert.match(deploy, /functions.*deploy.*driver_wallet.*ProjectRef/is);
  assert.match(deploy, /driver_wallet_return.*--no-verify-jwt/is);
  assert.match(deploy, /stripe_payment_webhook.*--no-verify-jwt/is);
});
