#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
source tool/ci/lib.sh
source test_servers/seed/e2e-user.env
export PATH="$(flutter_sdk_dir)/bin:$PATH"
cache="$repo_root/.cache/web-preview"
mkdir -p "$cache"
# A manual snapshot run can overlap a preview restart.
exec 9>"$cache/build.lock"
flock 9

flutter pub get --enforce-lockfile
cd app
worker_key=$(cat "$repo_root/pubspec.lock" tool/drift_worker.dart "$repo_root/tool/ci/pins.sh" | sha256sum | cut -d' ' -f1)
worker="$cache/drift_worker-$worker_key.js"
if [[ ! -f "$worker" ]]; then
  dart compile js -O2 --no-source-maps --packages=../.dart_tool/package_config.json \
    tool/drift_worker.dart -o "$worker.tmp.js"
  mv "$worker.tmp.js" "$worker"
fi
cp "$worker" web/drift_worker.js

# Match the sqlite3 package in pubspec.lock.
wasm_sha=fbcd2e8214f9231ea961e1b7706a22dd1194cfbfe6f26f13841b5aa7a0be1a1f
wasm="$cache/sqlite3-3.7.0.wasm"
if [[ ! -f "$wasm" ]] || ! verify_sha256 "$wasm" "$wasm_sha"; then
  curl -fsSL --retry 3 https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-3.7.0/sqlite3.wasm -o "$wasm.tmp"
  verify_sha256 "$wasm.tmp" "$wasm_sha"
  mv "$wasm.tmp" "$wasm"
fi
cp "$wasm" web/sqlite3.wasm

preview_args=(--no-pub --no-web-resources-cdn
  --target lib/main_preview.dart --dart-define=VIKUNJA_WEB_PREVIEW=true
  --dart-define="PREVIEW_USER=$E2E_USERNAME" --dart-define="PREVIEW_PASSWORD=$E2E_PASSWORD")

if [[ ${1:-} == --serve ]]; then
  exec 9>&-
  exec flutter run -d web-server --release --web-hostname=127.0.0.1 --web-port=8080 "${preview_args[@]}"
fi
flutter build web --no-wasm-dry-run "${preview_args[@]}"
