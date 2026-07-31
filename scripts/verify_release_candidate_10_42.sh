#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; cd "$ROOT"
strict="${STRICT_LOCKFILES:-0}"; skip_flutter="${SKIP_FLUTTER:-0}"; skip_admin="${SKIP_ADMIN:-0}"
args=(--enforce-functional-baseline); [[ "$strict" == 1 ]] && args+=(--strict-lockfiles)
python3 scripts/prepare_release_env_10_42.py --mode "${ENVIRONMENT_MODE:-development}"
python3 scripts/verify_release_candidate_10_42.py "${args[@]}"
flutter_cmd=(flutter); command -v fvm >/dev/null 2>&1 && flutter_cmd=(fvm flutter)
if [[ "$skip_flutter" != 1 ]]; then
  python3 scripts/check_toolchain_10_42.py --strict
  for app in apps/client_app apps/driver_app; do
    (cd "$app"; if [[ "$strict" == 1 ]]; then "${flutter_cmd[@]}" pub get --enforce-lockfile; else "${flutter_cmd[@]}" pub get; fi; "${flutter_cmd[@]}" analyze; "${flutter_cmd[@]}" test)
  done
fi
if [[ "$skip_admin" != 1 ]]; then
  (cd apps/admin_panel; if [[ "$strict" == 1 || -f package-lock.json ]]; then npm ci; else npm install; fi; npm run check)
fi
python3 scripts/verify_release_candidate_10_42.py "${args[@]}"
echo 'Etapa 10.42 validada.'
