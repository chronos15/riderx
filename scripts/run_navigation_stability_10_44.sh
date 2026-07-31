#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
SKIP_FLUTTER="${SKIP_FLUTTER:-false}"
SKIP_ANDROID_UNIT_TESTS="${SKIP_ANDROID_UNIT_TESTS:-false}"
SKIP_PREVIOUS_CONTRACTS="${SKIP_PREVIOUS_CONTRACTS:-false}"

python3 scripts/verify_stage_10_44.py --enforce-preserved

if [[ "$SKIP_PREVIOUS_CONTRACTS" != "true" ]]; then
  mapfile -t contract_files < <(find tests/regression/contracts -maxdepth 1 -type f -name '*.test.mjs' | sort)
  ((${#contract_files[@]} > 0)) || { echo 'Nenhum contrato da Etapa 10.43 encontrado.' >&2; exit 1; }
  node --test --test-reporter=spec "${contract_files[@]}"
fi

if [[ "$SKIP_FLUTTER" != "true" ]]; then
  (cd apps/client_app && if [[ -f pubspec.lock ]]; then flutter pub get --enforce-lockfile; else flutter pub get; fi && flutter test --no-pub)
  (cd apps/driver_app && if [[ -f pubspec.lock ]]; then flutter pub get --enforce-lockfile; else flutter pub get; fi && flutter test --no-pub)
fi

if [[ "$SKIP_ANDROID_UNIT_TESTS" != "true" ]]; then
  (cd apps/client_app/android && ./gradlew app:testDebugUnitTest --no-daemon)
  (cd apps/driver_app/android && ./gradlew app:testDebugUnitTest --no-daemon)
fi
