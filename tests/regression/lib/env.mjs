import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '../../..');

function parseEnvFile(filePath) {
  if (!fs.existsSync(filePath)) return {};
  const values = {};
  for (const rawLine of fs.readFileSync(filePath, 'utf8').split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const index = line.indexOf('=');
    if (index <= 0) continue;
    const key = line.slice(0, index).trim();
    let value = line.slice(index + 1).trim();
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    values[key] = value;
  }
  return values;
}

export function loadRegressionEnv() {
  const selected = process.env.RIDERX_E2E_ENV_FILE
    ? path.resolve(process.cwd(), process.env.RIDERX_E2E_ENV_FILE)
    : path.join(ROOT, 'tests/regression/.env');
  const loaded = parseEnvFile(selected);
  for (const [key, value] of Object.entries(loaded)) {
    if (process.env[key] === undefined) process.env[key] = value;
  }
  return { root: ROOT, envFile: selected };
}

export function required(name) {
  const value = process.env[name]?.trim();
  if (!value) throw new Error(`Variável obrigatória ausente: ${name}`);
  return value;
}

export function isLocalSupabaseUrl(value) {
  try {
    const url = new URL(value);
    return ['127.0.0.1', 'localhost', '::1', 'host.docker.internal'].includes(url.hostname);
  } catch {
    return false;
  }
}

export function assertSafeTestTarget(urlValue) {
  if (isLocalSupabaseUrl(urlValue)) return;
  const allowed = process.env.RIDERX_E2E_ALLOW_REMOTE === 'true';
  const confirmation = process.env.RIDERX_E2E_CONFIRM_DESTRUCTIVE === 'RIDERX_TEST_PROJECT_ONLY';
  const marker = process.env.RIDERX_E2E_PROJECT_MARKER?.trim();
  if (!allowed || !confirmation || !marker || marker.length < 6) {
    throw new Error(
      'Testes E2E destrutivos bloqueados para URL remota. Use somente um projeto de teste e configure ' +
      'RIDERX_E2E_ALLOW_REMOTE=true, RIDERX_E2E_CONFIRM_DESTRUCTIVE=RIDERX_TEST_PROJECT_ONLY ' +
      'e RIDERX_E2E_PROJECT_MARKER com um identificador exclusivo.',
    );
  }
  if (/prod|production|live/i.test(marker)) {
    throw new Error('O marcador do projeto remoto não pode indicar produção.');
  }
}

export function redactedTarget(urlValue) {
  try {
    const url = new URL(urlValue);
    return `${url.protocol}//${url.host}`;
  } catch {
    return '<url-inválida>';
  }
}
