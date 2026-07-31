#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 scripts/validate_stage_10_40.py
for app in apps/client_app apps/driver_app; do
  [ -f "$app/.env" ] || cp "$app/.env.example" "$app/.env"
  (cd "$app" && flutter pub get && flutter analyze && flutter test)
done
[ -f apps/admin_panel/.env ] || cp apps/admin_panel/.env.example apps/admin_panel/.env
(cd apps/admin_panel && npm install --ignore-scripts --no-audit --no-fund && npm run build)
