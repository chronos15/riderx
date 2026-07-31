export class SupabaseHttpError extends Error {
  constructor(message, { status, data, method, path }) {
    super(message);
    this.name = 'SupabaseHttpError';
    this.status = status;
    this.data = data;
    this.method = method;
    this.path = path;
  }
}

function encodeQuery(query = {}) {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(query)) {
    if (value === undefined || value === null) continue;
    params.set(key, String(value));
  }
  const text = params.toString();
  return text ? `?${text}` : '';
}

export class SupabaseHttp {
  constructor({ url, apikey, accessToken = null }) {
    this.url = url.replace(/\/$/, '');
    this.apikey = apikey;
    this.accessToken = accessToken;
  }

  withToken(accessToken) {
    return new SupabaseHttp({ url: this.url, apikey: this.apikey, accessToken });
  }

  async request(path, { method = 'GET', body, headers = {}, allow = [] } = {}) {
    const response = await fetch(`${this.url}${path}`, {
      method,
      headers: {
        apikey: this.apikey,
        Authorization: `Bearer ${this.accessToken ?? this.apikey}`,
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    let data = null;
    if (text) {
      try { data = JSON.parse(text); } catch { data = text; }
    }
    if (!response.ok && !allow.includes(response.status)) {
      const detail = typeof data === 'object' && data
        ? data.message ?? data.error_description ?? data.error ?? JSON.stringify(data)
        : String(data ?? response.statusText);
      throw new SupabaseHttpError(`${method} ${path}: ${detail}`, {
        status: response.status,
        data,
        method,
        path,
      });
    }
    return { status: response.status, data, headers: response.headers };
  }

  async signIn(email, password) {
    const result = await this.request('/auth/v1/token?grant_type=password', {
      method: 'POST',
      body: { email, password },
    });
    return result.data;
  }

  async adminCreateUser({ email, password, metadata = {} }) {
    const result = await this.request('/auth/v1/admin/users', {
      method: 'POST',
      body: {
        email,
        password,
        email_confirm: true,
        user_metadata: metadata,
      },
    });
    return result.data;
  }

  async adminDeleteUser(userId) {
    return this.request(`/auth/v1/admin/users/${encodeURIComponent(userId)}`, {
      method: 'DELETE',
      allow: [404],
    });
  }

  async rest(table, { method = 'GET', query = {}, body, returning = false, count = false, allow = [] } = {}) {
    const headers = {};
    const prefer = [];
    if (returning) prefer.push('return=representation');
    if (count) prefer.push('count=exact');
    if (prefer.length) headers.Prefer = prefer.join(',');
    return this.request(`/rest/v1/${table}${encodeQuery(query)}`, {
      method,
      body,
      headers,
      allow,
    });
  }

  async rpc(name, args = {}) {
    const result = await this.request(`/rest/v1/rpc/${name}`, {
      method: 'POST',
      body: args,
    });
    return result.data;
  }
}

export function expectRejected(error, patterns = []) {
  const message = `${error?.message ?? error} ${JSON.stringify(error?.data ?? '')}`;
  if (patterns.length && !patterns.some((pattern) => pattern.test(message))) {
    throw new Error(`Falha rejeitada por motivo inesperado: ${message}`);
  }
  return true;
}
