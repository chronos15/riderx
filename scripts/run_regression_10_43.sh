#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-contracts}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p artifacts/regression

run_node_folder() {
  local folder="$1" log="$2"
  mapfile -t files < <(find "$folder" -maxdepth 1 -type f -name '*.test.mjs' | sort)
  ((${#files[@]} > 0)) || { echo "Nenhum teste em $folder" >&2; exit 1; }
  node --test --test-reporter=spec "${files[@]}" | tee "artifacts/regression/$log"
}

python scripts/verify_stage_10_43.py --enforce-functional-baseline
run_node_folder tests/regression/contracts contracts.log

if command -v flutter >/dev/null 2>&1; then
  (cd apps/client_app && if [[ -f pubspec.lock ]]; then flutter pub get --enforce-lockfile; else flutter pub get; fi && flutter test --no-pub)
  (cd apps/driver_app && if [[ -f pubspec.lock ]]; then flutter pub get --enforce-lockfile; else flutter pub get; fi && flutter test --no-pub)
fi
if command -v npm >/dev/null 2>&1; then
  (cd apps/admin_panel && if [[ -f package-lock.json ]]; then npm ci; else npm install; fi && npm run typecheck)
fi

if [[ "$MODE" == "local" || "$MODE" == "all" ]]; then
  command -v supabase >/dev/null 2>&1 || { echo 'Supabase CLI ausente.' >&2; exit 1; }
  supabase start
  trap 'supabase stop --no-backup >/dev/null 2>&1 || true' EXIT
  supabase db reset
  supabase status -o env > /tmp/riderx-supabase.env
  set -a
  # shellcheck disable=SC1091
  source /tmp/riderx-supabase.env
  set +a
  export SUPABASE_URL="${API_URL:-${SUPABASE_URL:-}}"
  export SUPABASE_ANON_KEY="${ANON_KEY:-${PUBLISHABLE_KEY:-}}"
  export SUPABASE_SERVICE_ROLE_KEY="${SERVICE_ROLE_KEY:-${SECRET_KEY:-}}"
  [[ -n "$SUPABASE_URL" && -n "$SUPABASE_ANON_KEY" && -n "$SUPABASE_SERVICE_ROLE_KEY" ]]
  export RIDERX_RUN_E2E=true
  run_node_folder tests/regression/e2e e2e-local.log
elif [[ "$MODE" == "remote" ]]; then
  export RIDERX_RUN_E2E=true
  run_node_folder tests/regression/e2e e2e-remote.log
fi
