import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const migration = fs.readFileSync(
  path.join(root, 'supabase/migrations/039_stage10_41_security_hardening_compatibility.sql'),
  'utf8',
);

const requiredContracts = [
  ['perfil protege role', /new\.role\s+is\s+distinct\s+from\s+old\.role/i],
  ['perfil protege status', /new\.status\s+is\s+distinct\s+from\s+old\.status/i],
  ['motorista protege aprovação', /new\.approval_status\s+is\s+distinct\s+from\s+old\.approval_status/i],
  ['motorista protege localização', /new\.current_location\s+is\s+distinct\s+from\s+old\.current_location/i],
  ['veículo reabre análise', /new\.status\s*:=\s*'pending'/i],
  ['documento reabre análise', /new\.rejection_reason\s*:=\s*null/i],
  ['autoaprovação depende de test mode', /allow_test_mode[\s\S]+modo de motorista teste está desativado/i],
  ['alteração administrativa audita', /admin_set_user_role_rpc[\s\S]+admin_logs/i],
];

test('migration 039 mantém contratos sensíveis', async (t) => {
  for (const [name, pattern] of requiredContracts) {
    await t.test(name, () => assert.match(migration, pattern));
  }
});

test('não existe grant público para RPC administrativa', () => {
  assert.doesNotMatch(
    migration,
    /grant\s+execute\s+on\s+function\s+public\.admin_set_user_role_rpc[^;]+\s+to\s+public/i,
  );
});
