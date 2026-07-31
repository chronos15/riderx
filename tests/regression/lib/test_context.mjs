import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { assertSafeTestTarget, loadRegressionEnv, redactedTarget, required } from './env.mjs';
import { SupabaseHttp } from './supabase_http.mjs';

loadRegressionEnv();

function slug() {
  return `${Date.now().toString(36)}${crypto.randomBytes(3).toString('hex')}`;
}

function makeCpf(seed) {
  const digits = [...crypto.createHash('sha256').update(seed).digest().subarray(0, 9)]
    .map((value) => value % 10);
  if (digits.every((value) => value === digits[0])) digits[8] = (digits[8] + 1) % 10;
  const check = (base, factor) => {
    const sum = base.reduce((total, digit, index) => total + digit * (factor - index), 0);
    const remainder = (sum * 10) % 11;
    return remainder === 10 ? 0 : remainder;
  };
  digits.push(check(digits, 10));
  digits.push(check(digits, 11));
  return digits.join('');
}

export class RegressionContext {
  constructor() {
    this.url = required('SUPABASE_URL');
    this.anonKey = required('SUPABASE_ANON_KEY');
    this.serviceRoleKey = required('SUPABASE_SERVICE_ROLE_KEY');
    assertSafeTestTarget(this.url);
    this.admin = new SupabaseHttp({ url: this.url, apikey: this.serviceRoleKey });
    this.runId = `e2e_${slug()}`;
    this.city = `RiderX E2E ${this.runId}`;
    this.password = `Rx!${crypto.randomBytes(10).toString('base64url')}9a`;
    this.users = [];
    this.created = { regionIds: [], fareIds: [] };
    this.originalOperationSettings = null;
  }

  describeTarget() {
    return `${redactedTarget(this.url)} (${this.runId})`;
  }

  async createUser(role, suffix = role) {
    const email = `${this.runId}.${suffix}@example.test`;
    const created = await this.admin.adminCreateUser({
      email,
      password: this.password,
      metadata: {
        name: `E2E ${suffix}`,
        role,
        ...(role === 'client' ? { tax_document: makeCpf(`${this.runId}-${suffix}`) } : {}),
      },
    });
    const user = created.user ?? created;
    assert.ok(user?.id, `Usuário ${suffix} não foi criado.`);
    this.users.push(user.id);

    await this.admin.rest('profiles', {
      method: 'PATCH',
      query: { id: `eq.${user.id}` },
      body: { role, status: 'active', name: `E2E ${suffix}` },
      returning: true,
    });

    const session = await new SupabaseHttp({ url: this.url, apikey: this.anonKey })
      .signIn(email, this.password);
    assert.ok(session?.access_token, `Login ${suffix} não retornou token.`);
    return {
      id: user.id,
      email,
      role,
      session,
      api: new SupabaseHttp({
        url: this.url,
        apikey: this.anonKey,
        accessToken: session.access_token,
      }),
    };
  }

  async createDriver(suffix, { lat = -16.6799, lng = -49.2550 } = {}) {
    const user = await this.createUser('driver', suffix);
    const ensured = await user.api.rpc('ensure_driver_profile_rpc');
    const driverId = ensured?.driver?.id;
    assert.ok(driverId, `RPC ensure_driver_profile_rpc não criou ${suffix}.`);

    await this.admin.rest('drivers', {
      method: 'PATCH',
      query: { id: `eq.${driverId}` },
      body: {
        approval_status: 'approved',
        is_online: false,
      },
      returning: true,
    });

    const plate = `E2E${crypto.randomBytes(2).toString('hex').toUpperCase()}`.slice(0, 7);
    const vehicleResult = await this.admin.rest('vehicles', {
      method: 'POST',
      body: {
        driver_id: driverId,
        brand: 'RiderX',
        model: 'Regression',
        year: 2026,
        color: 'Preto',
        plate,
        category: 'x_compact',
        vehicle_type: 'car',
        status: 'approved',
        is_primary: true,
      },
      returning: true,
    });
    const vehicle = Array.isArray(vehicleResult.data) ? vehicleResult.data[0] : vehicleResult.data;
    assert.ok(vehicle?.id, `Veículo ${suffix} não foi criado.`);

    await this.admin.rest('driver_payment_settings', {
      method: 'POST',
      body: { driver_id: driverId },
      returning: false,
      allow: [409],
    });
    await this.admin.rest('driver_payment_capabilities', {
      method: 'POST',
      body: {
        driver_id: driverId,
        method: 'cash',
        payment_timing: 'postpaid',
        payment_channel: 'physical',
        enabled: true,
      },
      returning: false,
      allow: [409],
    });

    await user.api.rpc('set_driver_online_v2', { p_status: true });
    await user.api.rpc('update_driver_location_rpc', {
      p_lat: lat,
      p_lng: lng,
      p_bearing: 0,
      p_speed_mps: 0,
      p_accuracy_m: 3,
      p_recorded_at: new Date().toISOString(),
      p_source: 'geolocator',
    });

    return { ...user, driverId, vehicleId: vehicle.id, lat, lng };
  }

  async seedOperationArea() {
    const settings = await this.admin.rest('platform_operation_settings', {
      query: { id: 'eq.1', select: '*' },
    });
    this.originalOperationSettings = Array.isArray(settings.data) ? settings.data[0] : null;

    const regionResult = await this.admin.rest('service_regions', {
      method: 'POST',
      body: {
        name: this.city,
        city: this.city,
        state: 'GO',
        active: true,
        base_multiplier: 1,
        geojson: null,
      },
      returning: true,
    });
    const region = Array.isArray(regionResult.data) ? regionResult.data[0] : regionResult.data;
    assert.ok(region?.id, 'Região E2E não foi criada.');
    this.created.regionIds.push(region.id);

    await this.admin.rest('service_region_categories', {
      method: 'POST',
      body: {
        region_id: region.id,
        category_code: 'x_compact',
        active: true,
        fare_multiplier: 1,
      },
      returning: true,
    });

    const fareResult = await this.admin.rest('fare_settings', {
      method: 'POST',
      body: {
        city: this.city,
        base_fare: 5,
        price_per_km: 2,
        price_per_minute: 0.4,
        minimum_fare: 8,
        platform_fee_percent: 20,
        search_radius_km: 5,
        active: true,
      },
      returning: true,
    });
    const fare = Array.isArray(fareResult.data) ? fareResult.data[0] : fareResult.data;
    if (fare?.id) this.created.fareIds.push(fare.id);
    return { region, fare };
  }

  async getOne(table, filters, select = '*') {
    const result = await this.admin.rest(table, {
      query: { ...filters, select, limit: 1 },
    });
    return Array.isArray(result.data) ? result.data[0] ?? null : result.data;
  }

  async cleanup() {
    const errors = [];
    const safe = async (label, fn) => {
      try { await fn(); } catch (error) { errors.push(`${label}: ${error.message}`); }
    };

    let requestIds = [];
    await safe('listar solicitações', async () => {
      const result = await this.admin.rest('ride_requests', {
        query: { pickup_address: `like.E2E ${this.runId}%`, select: 'id' },
      });
      requestIds = (result.data ?? []).map((item) => item.id).filter(Boolean);
    });
    if (requestIds.length) {
      const inFilter = `in.(${requestIds.join(',')})`;
      await safe('corridas', () => this.admin.rest('rides', {
        method: 'DELETE', query: { ride_request_id: inFilter }, allow: [404],
      }));
      await safe('solicitações', () => this.admin.rest('ride_requests', {
        method: 'DELETE', query: { id: inFilter }, allow: [404],
      }));
    }
    for (const id of this.created.fareIds) {
      await safe(`tarifa ${id}`, () => this.admin.rest('fare_settings', {
        method: 'DELETE', query: { id: `eq.${id}` }, allow: [404],
      }));
    }
    for (const id of this.created.regionIds) {
      await safe(`região ${id}`, () => this.admin.rest('service_regions', {
        method: 'DELETE', query: { id: `eq.${id}` }, allow: [404],
      }));
    }
    if (this.originalOperationSettings?.id) {
      const { id, created_at: _createdAt, updated_at: _updatedAt, ...settings } = this.originalOperationSettings;
      await safe('configurações operacionais', () => this.admin.rest('platform_operation_settings', {
        method: 'PATCH', query: { id: `eq.${id}` }, body: settings, allow: [404],
      }));
    }
    for (const id of [...this.users].reverse()) {
      await safe(`usuário ${id}`, () => this.admin.adminDeleteUser(id));
    }
    if (errors.length) {
      console.warn(`[cleanup ${this.runId}] ${errors.join(' | ')}`);
    }
  }
}
