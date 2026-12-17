#!/usr/bin/env bash
# The tests behind the CI check `checks`, without the contract tests
# (decision log: Releases). Without arguments it runs them all, one after the
# other; CI runs them in parts on runners of their own:
#   tool/ci/test.sh app <shard> <shards> [sweep-shards]   the app's test files of that shard
#   tool/ci/test.sh packages               the packages, the plugins and the
#                                          reruns in Europe/Berlin
#   tool/ci/test.sh --parallel             all of them, the app's beside the
#                                          others', each part into a log
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
  echo "usage: tool/ci/test.sh [app <shard> <shards> [sweep-shards] | packages [libraries|plugins] | --parallel]" >&2
  exit 2
}

part=all
case "${1:-}" in
  '') ;;
  app)
    if [[ $# -lt 3 || $# -gt 4 ]] || ! valid_shard "$2" "$3"; then
      usage
    fi
    part=app shard="$2" shards="$3" sweep_shards=0
    if [[ $# -eq 4 ]]; then
      valid_shard "$4" "$(($3 - 1))" || usage
      sweep_shards="$4"
    fi
    ;;
  packages)
    case "${2:-}" in
      '') part=packages ;;
      libraries | plugins) part="$2" ;;
      *) usage ;;
    esac
    [[ $# -le 2 ]] || usage
    ;;
  --parallel)
    [[ $# -eq 1 ]] || usage
    part="${1#--}"
    ;;
  *) usage ;;
esac

setup_flutter
concurrency="--concurrency=$(flutter_test_concurrency)"
# West of UTC and with DST, where a server's UTC time falls on another local
# day; in UTC, GitHub's runners' zone, a missing toLocal() goes unseen.
export TZ=America/Los_Angeles

# On CI a run whose native assets failed to build runs once more: the sqlite3
# build hook does not check its download's HTTP status, so a download cut
# short fails the build, and the next run fetches the file again.
flutter_test() {
  if [[ "${CI:-}" != true ]]; then
    flutter test --no-pub "$@"
    return
  fi
  local log status=0
  log="$(mktemp)"
  flutter test --no-pub "$@" 2>&1 | tee "$log" || status=$?
  if ((status != 0)) && grep -q 'Building native assets failed' "$log"; then
    echo "The native assets failed to build; once more." >&2
    status=0
    flutter test --no-pub "$@" || status=$?
  fi
  rm -f "$log"
  return "$status"
}

# The date math around a DST change needs a zone that has one: the test files
# of the current package that import test/helpers/berlin.dart run once more
# there.
run_again_in_berlin() {
  local files=() file
  while IFS= read -r file; do
    files+=("$file")
  done < <(grep -rlF --include='*_test.dart' "helpers/berlin.dart'" test | sort)
  if [[ ${#files[@]} -eq 0 ]]; then
    echo "error: no test of $(basename "$PWD") imports test/helpers/berlin.dart" >&2
    return 1
  fi
  TZ=Europe/Berlin flutter_test "$concurrency" "${files[@]}"
}

# Start large widget suites first and spread them across runners.
app_files() {
  if ((sweep_shards == 0)); then
    test_files_of_shard test "$shard" "$shards"
    return
  fi
  python3 -I - "$((shard - sweep_shards))" "$((shards - sweep_shards))" "$@" <<'PYTHON'
from pathlib import Path
import sys

def weight(path):
    source = path.read_bytes()
    return source.count(b'testWidgets('), len(source), path

shard, count = map(int, sys.argv[1:3])
sweeps = set(map(Path, sys.argv[3:]))
files = (p for p in Path('test').rglob('*_test.dart') if p.is_file() and p not in sweeps)
for path in sorted(files, key=weight, reverse=True)[shard - 1::count]:
    print(path)
PYTHON
}

# Flutter starts every file on every shard with --total-shards. Reserve
# that for the few files too slow to fit on one runner.
app_shard() {
  local files=() file
  # Start the two longest suites together.
  local sweeps=(test/a11y/{overlays,shell}_sweep_test.dart) suite
  for suite in test/a11y/*_sweep_test.dart; do
    if [[ "$suite" == "${sweeps[0]}" || "$suite" == "${sweeps[1]}" ]]; then
      continue
    fi
    sweeps+=("$suite")
  done
  sweeps+=(test/app/accessibility_smoke_test.dart)
  if ((shard <= sweep_shards)); then
    flutter_test "$concurrency" --total-shards="$sweep_shards" --shard-index="$((shard - 1))" \
      "${sweeps[@]}"
    return
  fi
  while IFS= read -r file; do
    files+=("$file")
  done < <(app_files "${sweeps[@]}")
  if [[ ${#files[@]} -eq 0 ]]; then
    echo "error: shard ${shard} of ${shards} has no test file" >&2
    return 1
  fi
  echo "Shard ${shard} of ${shards}: ${#files[@]} test files"
  flutter_test "$concurrency" "${files[@]}"
}

library_tests() {
  (cd "${repo_root}/packages/vikunja_domain" && flutter_test "$concurrency")
  (cd "${repo_root}/packages/vikunja_logic" && flutter_test "$concurrency" && run_again_in_berlin)
  (cd "${repo_root}/packages/vikunja_api" && flutter_test "$concurrency" --exclude-tags contract)
}

plugin_tests() {
  (cd "${repo_root}/plugins/vikunja_widgets" && flutter_test "$concurrency")
  (cd "${repo_root}/plugins/vikunja_storage_flush" && flutter_test "$concurrency")
  (cd "${repo_root}/plugins/vikunja_action_hold" && flutter_test "$concurrency")
}

package_tests() {
  library_tests
  plugin_tests
}

case "$part" in
  libraries)
    library_tests
    ;;
  plugins)
    (cd "${repo_root}/app" && run_again_in_berlin)
    plugin_tests
    ;;
  all)
    (cd "${repo_root}/app" && flutter_test "$concurrency" && run_again_in_berlin)
    package_tests
    ;;
  app)
    (cd "${repo_root}/app" && app_shard)
    ;;
  packages)
    (cd "${repo_root}/app" && run_again_in_berlin)
    package_tests
    ;;
  parallel)
    logs="$(mktemp -d)"
    # A script's background jobs ignore Ctrl-C.
    trap 'trap - INT TERM; kill 0' INT TERM
    (cd "${repo_root}/app" && flutter_test "$concurrency" && run_again_in_berlin) >"${logs}/app.log" 2>&1 &
    app=$!
    package_tests >"${logs}/packages.log" 2>&1 &
    packages=$!
    echo "The app's tests and the others' run side by side, into ${logs}/app.log and ${logs}/packages.log"
    failed=()
    wait "$app" || failed+=(app)
    wait "$packages" || failed+=(packages)
    if ((${#failed[@]})); then
      for log in "${failed[@]}"; do
        tail -n 40 "${logs}/${log}.log" >&2
        echo "error: the ${log} part failed; its log: ${logs}/${log}.log" >&2
      done
      exit 1
    fi
    echo "All passed; the logs: ${logs}"
    ;;
esac
