#!/usr/bin/env bash
# The static checks of the CI job `checks`; runs the same locally
# (decision log: Releases).
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$repo_root"

# Only build_runner's code is committed; git ignores the l10n code
# (decision log: Languages). Compared with the state before the generators run,
# so that uncommitted local edits do not fail it; in CI the tree starts clean.
app_lib_state() {
  git status --porcelain --untracked-files=all -- app/lib
  git diff --no-ext-diff -- app/lib | cksum
}
part="${1:-all}"
case "$part" in
  all | generate | analyze | tools | release-tools) ;;
  *) echo "unknown check: $part" >&2; exit 2 ;;
esac

if [[ "$part" == all || "$part" == generate ]]; then
  before="$(app_lib_state)"
  setup_flutter_with_codegen
  if [[ "$(app_lib_state)" != "$before" ]]; then
    git status --short -- app/lib
    echo "error: generated code is stale. Run: cd app && dart run build_runner build" >&2
    exit 1
  fi
elif [[ "$part" != release-tools ]]; then
  setup_flutter
fi

if [[ "$part" == all || "$part" == analyze ]]; then
  tool/check_format.sh
  tool/check_pure_dart_packages.sh
  python3 -I tool/build_android_notices.py --self-test
  python3 -I tool/build_android_notices.py --check
  python3 -I tool/ci/desugar_source.py --check-manifest
  python3 -I tool/e2e/ui.py --self-test
  flutter analyze --no-pub
fi

if [[ "$part" == all || "$part" == tools ]]; then
  python3 -I -m unittest discover -s tool/ci -p 'test_[a-p]*.py'
fi

if [[ "$part" == all || "$part" == release-tools ]]; then
  python3 -I -m unittest discover -s tool/ci -p 'test_[!a-p]*.py'
  if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -x tool/ci/*.sh tool/*.sh tool/e2e/*.sh branding/*.sh
  elif [[ "${CI:-}" == true ]]; then
    echo "error: shellcheck is not installed, and CI needs it" >&2
    exit 1
  else
    echo "shellcheck is not installed; skipped."
  fi
fi
