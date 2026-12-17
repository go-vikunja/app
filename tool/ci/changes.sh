#!/usr/bin/env bash
set -euo pipefail

select_checks() {
  local android=false ios=false contract=false path
  while IFS= read -r -d '' path; do
    case "$path" in
      app/android/* | plugins/*/android/* | tool/ci/android.sh | tool/ci/elf_alignment.py | tool/check_exported_components.py)
        android=true ;;
      app/ios/* | plugins/*/ios/* | tool/ci/ios.sh | tool/ci/ios_notices.py | tool/ci/required_reason_apis.py)
        ios=true ;;
      app/test/contract/* | test_servers/* | tool/ci/contract.sh | tool/wait_for_test_servers.sh)
        contract=true ;;
      pubspec.* | */pubspec.* | tool/ci/lib.sh | tool/ci/pins.sh)
        android=true ios=true contract=true ;;
      app/assets/* | app/l10n.yaml | app/lib/main.dart | app/lib/bootstrap/* | app/lib/core/* | plugins/*)
        android=true ios=true ;;
    esac
    case "$path" in
      packages/* | app/lib/core/* | app/lib/features/*/application/* | app/lib/features/*/data/* | app/lib/features/*/domain/* | app/test/helpers/*)
        contract=true ;;
    esac
  done
  printf 'android=%s\nios=%s\ncontract=%s\n' "$android" "$ios" "$contract"
}

if [[ "${GITHUB_EVENT_NAME:-}" == pull_request ]]; then
  # The first parent of GitHub's merge commit is the tested base.
  git diff --no-renames --name-only -z HEAD^1 HEAD | select_checks >>"$GITHUB_OUTPUT"
else
  printf 'android=true\nios=true\ncontract=true\n' >>"$GITHUB_OUTPUT"
fi
