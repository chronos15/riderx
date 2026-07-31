import test from 'node:test';
import assert from 'node:assert/strict';
import { RegressionContext } from '../lib/test_context.mjs';
import { expectRejected } from '../lib/supabase_http.mjs';

const enabled = process.env.RIDERX_RUN_E2E === 'true';

test('RLS impede escalada e autoaprovação', { skip: !enabled }, async (t) => {
  const ctx = new RegressionContext();
  t.after(() => ctx.cleanup());
  const client = await ctx.createUser('client', 'security-client');

  await t.test('cliente não promove o próprio perfil', async () => {
    await assert.rejects(
      client.api.rest('profiles', {
        method: 'PATCH',
        query: { id: `eq.${client.id}` },
        body: { role: 'admin', status: 'active' },
        returning: true,
      }),
      (error) => expectRejected(error, [/sensíveis/i, /permission/i, /42501/i]),
    );
    const profile = await ctx.getOne('profiles', { id: `eq.${client.id}` });
    assert.equal(profile.role, 'client');
  });

  const driver = await ctx.createUser('driver', 'security-driver');
  const ensured = await driver.api.rpc('ensure_driver_profile_rpc');
  const driverId = ensured.driver.id;

  await t.test('motorista não altera approval_status diretamente', async () => {
    await assert.rejects(
      driver.api.rest('drivers', {
        method: 'PATCH',
        query: { id: `eq.${driverId}` },
        body: { approval_status: 'approved', is_online: true, rating: 5 },
        returning: true,
      }),
      (error) => expectRejected(error, [/RPC segura/i, /permission/i, /42501/i]),
    );
    const row = await ctx.getOne('drivers', { id: `eq.${driverId}` });
    assert.equal(row.approval_status, 'pending');
    assert.equal(row.is_online, false);
  });

  await t.test('veículo inserido pelo motorista permanece pending', async () => {
    const inserted = await driver.api.rest('vehicles', {
      method: 'POST',
      body: {
        driver_id: driverId,
        brand: 'E2E', model: 'Security', year: 2026, color: 'Preto',
        plate: `S${ctx.runId.slice(-6)}`.toUpperCase(), category: 'x_compact', status: 'approved',
      },
      returning: true,
    });
    const vehicle = inserted.data[0];
    assert.equal(vehicle.status, 'pending');

    await assert.rejects(
      driver.api.rest('vehicles', {
        method: 'PATCH', query: { id: `eq.${vehicle.id}` }, body: { status: 'approved' }, returning: true,
      }),
      (error) => expectRejected(error, [/não pode aprovar/i, /permission/i, /42501/i]),
    );
  });

  await t.test('documento inserido pelo motorista permanece pending', async () => {
    const inserted = await driver.api.rest('driver_documents', {
      method: 'POST',
      body: { driver_id: driverId, document_type: 'cnh', file_url: 'e2e://cnh', status: 'approved' },
      returning: true,
    });
    assert.equal(inserted.data[0].status, 'pending');
  });
});
