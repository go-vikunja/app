#!/usr/bin/env bash
# Only the Linux test SDK omits mobile and web artifacts.
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

on_ci_runner || exit 1
sdk="$(flutter_sdk_dir)"
unused="$(mktemp -d)"
for path in "$sdk"/{.pub-preload-cache,bin/cache/flutter_web_sdk,bin/cache/artifacts/engine/android-*}; do
  if [[ -d "$path" ]]; then
    mv "$path" "$unused/"
  fi
done
