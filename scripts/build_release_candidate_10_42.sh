#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; cd "$ROOT"
flutter_cmd=(flutter); command -v fvm >/dev/null 2>&1 && flutter_cmd=(fvm flutter)
python3 scripts/prepare_release_env_10_42.py --mode release
python3 scripts/check_toolchain_10_42.py --strict
python3 scripts/verify_release_candidate_10_42.py --strict-lockfiles --enforce-functional-baseline
for app in client_app driver_app; do
  [[ -f "apps/$app/android/key.properties" ]] || { echo "$app sem android/key.properties" >&2; exit 1; }
  (cd "apps/$app"; "${flutter_cmd[@]}" pub get --enforce-lockfile; "${flutter_cmd[@]}" analyze; "${flutter_cmd[@]}" test; "${flutter_cmd[@]}" build appbundle --release; "${flutter_cmd[@]}" build apk --release)
done
(cd apps/admin_panel; npm ci; npm run build)
out="$ROOT/release-output/10.42-RC1.1"; mkdir -p "$out/admin-panel"
find apps -path '*/build/app/outputs/*' -type f -exec cp {} "$out/" \;
cp -R apps/admin_panel/dist/. "$out/admin-panel/"
(cd "$out"; find . -type f ! -name SHA256SUMS.txt -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.txt)
echo "Release Candidate criado em $out"
