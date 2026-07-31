#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-quality}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
python3 scripts/verify_stage_10_45.py --enforce-preserved
node --test --test-reporter=spec tests/regression/contracts/*.test.mjs
[[ "$MODE" == "contracts" ]] && exit 0
if command -v flutter >/dev/null 2>&1; then
  (cd apps/driver_app && flutter analyze && flutter test)
else
  echo '[WARN] Flutter não encontrado.'
fi
if command -v npm >/dev/null 2>&1; then
  (cd apps/admin_panel && { [[ -f package-lock.json ]] && npm ci || npm install; } && npm run typecheck)
fi
if [[ "$MODE" == "local" ]]; then
  scripts/run_regression_10_43.sh local
fi
