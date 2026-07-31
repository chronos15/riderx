#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

EXPECTED_WRAPPER_SHA='81a82aaea5abcc8ff68b3dfcb58b3c3c429378efd98e7433460610fecd7ae45f'
EXPECTED_DIST_SHA='20f1b1176237254a6fc204d8434196fa11a4cfb387567519c61556e8710aed78'

flutter_cmd=(flutter)
if command -v fvm >/dev/null 2>&1; then flutter_cmd=(fvm flutter); fi
command -v "${flutter_cmd[0]}" >/dev/null 2>&1 || { echo 'Flutter/FVM não encontrado.' >&2; exit 1; }
command -v java >/dev/null 2>&1 || { echo 'Java 21 não encontrado no PATH.' >&2; exit 1; }
java_major="$(java -version 2>&1 | sed -nE 's/.*version "(1\.)?([0-9]+).*/\2/p' | head -1)"
[[ "$java_major" == 21 ]] || { echo "Java 21 obrigatório; encontrado ${java_major:-desconhecido}." >&2; exit 1; }

wrapper_ok() {
  local android="$1"
  [[ -f "$android/gradle/wrapper/gradle-wrapper.jar" ]] || return 1
  [[ "$(sha256sum "$android/gradle/wrapper/gradle-wrapper.jar" | awk '{print $1}')" == "$EXPECTED_WRAPPER_SHA" ]] || return 1
  grep -q 'gradle-8\.13-bin\.zip' "$android/gradle/wrapper/gradle-wrapper.properties" || return 1
  grep -q "distributionSha256Sum=$EXPECTED_DIST_SHA" "$android/gradle/wrapper/gradle-wrapper.properties" || return 1
}

update_wrapper() {
  local app="$1" android="$ROOT/$app/android"
  if wrapper_ok "$android"; then
    echo "[OK] $app já possui Wrapper Gradle 8.13."
    return
  fi
  local backup
  backup="$(mktemp -d)"
  cp -a "$android/gradlew" "$android/gradlew.bat" "$android/gradle/wrapper" "$backup/"
  trap 'rm -rf "$backup"' RETURN
  if ! (cd "$android" && chmod +x gradlew && ./gradlew --no-daemon --warning-mode=summary wrapper --gradle-version 8.13 --distribution-type bin --gradle-distribution-sha256-sum "$EXPECTED_DIST_SHA"); then
    cp -a "$backup/gradlew" "$backup/gradlew.bat" "$android/"
    rm -rf "$android/gradle/wrapper" && cp -a "$backup/wrapper" "$android/gradle/"
    return 1
  fi
  if ! wrapper_ok "$android"; then
    (cd "$android" && chmod +x gradlew && ./gradlew --no-daemon --warning-mode=summary wrapper --gradle-version 8.13 --distribution-type bin --gradle-distribution-sha256-sum "$EXPECTED_DIST_SHA")
  fi
  wrapper_ok "$android" || { echo "Wrapper inválido após atualização em $app." >&2; return 1; }
  rm -rf "$backup"
  trap - RETURN
}

update_wrapper apps/client_app
update_wrapper apps/driver_app
python3 scripts/check_toolchain_10_42.py --strict
python3 scripts/prepare_release_env_10_42.py --mode development

backup="$(mktemp -d)"
lockfiles=(apps/client_app/pubspec.lock apps/driver_app/pubspec.lock apps/admin_panel/package-lock.json artifacts/release_candidate/LOCKFILES_MANIFEST.json)
for f in "${lockfiles[@]}"; do
  if [[ -f "$f" ]]; then mkdir -p "$backup/$(dirname "$f")"; cp "$f" "$backup/$f"; fi
done
restore_locks() {
  for f in "${lockfiles[@]}"; do
    if [[ -f "$backup/$f" ]]; then mkdir -p "$(dirname "$f")"; cp "$backup/$f" "$f"; else rm -f "$f"; fi
  done
}
trap 'restore_locks; rm -rf "$backup"' ERR
(cd apps/client_app && "${flutter_cmd[@]}" pub get)
(cd apps/driver_app && "${flutter_cmd[@]}" pub get)
(cd apps/admin_panel && npm install --package-lock-only --ignore-scripts --no-audit --no-fund)
python3 scripts/write_lockfile_manifest_10_42.py
python3 scripts/verify_release_candidate_10_42.py --strict-lockfiles --enforce-functional-baseline
trap - ERR
rm -rf "$backup"
echo 'Lockfiles da Etapa 10.42 RC1.1 gerados e validados.'
