#!/usr/bin/env bash
# The tests behind the CI check `checks`, without the contract tests
# (decision log: Releases). Without arguments it runs them all, one after the
# other; CI runs them in parts on runners of their own:
#   tool/ci/test.sh app <shard> <shards>   the app's test files of that shard
#   tool/ci/test.sh packages               the packages, the plugins and the
#                                          reruns in Europe/Berlin
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
  echo "usage: tool/ci/test.sh [app <shard> <shards> | packages]" >&2
  exit 2
}

part=all
case "${1:-}" in
  '') ;;
  app)
    if [[ $# -ne 3 ]] || ! valid_shard "$2" "$3"; then
      usage
    fi
    part=app shard="$2" shards="$3"
    ;;
  packages)
    [[ $# -eq 1 ]] || usage
    part=packages
    ;;
  *) usage ;;
esac

setup_flutter
concurrency="--concurrency=$(flutter_test_concurrency)"
# West of UTC and with DST, where a server's UTC time falls on another local
# day; in UTC, GitHub's runners' zone, a missing toLocal() goes unseen.
export TZ=America/Los_Angeles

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
  TZ=Europe/Berlin flutter test "$concurrency" "${files[@]}"
}

# Every file runs in exactly one shard, as `flutter test` would run it.
app_shard() {
  local files=() file
  while IFS= read -r file; do
    files+=("$file")
  done < <(test_files_of_shard test "$shard" "$shards")
  if [[ ${#files[@]} -eq 0 ]]; then
    echo "error: shard ${shard} of ${shards} has no test file" >&2
    return 1
  fi
  echo "Shard ${shard} of ${shards}: ${#files[@]} test files"
  flutter test "$concurrency" "${files[@]}"
}

package_tests() {
  (cd "${repo_root}/packages/vikunja_domain" && flutter test "$concurrency")
  (cd "${repo_root}/packages/vikunja_logic" && flutter test "$concurrency" && run_again_in_berlin)
  (cd "${repo_root}/packages/vikunja_api" && flutter test "$concurrency" --exclude-tags contract)
  (cd "${repo_root}/plugins/vikunja_widgets" && flutter test "$concurrency")
  (cd "${repo_root}/plugins/vikunja_storage_flush" && flutter test "$concurrency")
  (cd "${repo_root}/plugins/vikunja_action_hold" && flutter test "$concurrency")
}

case "$part" in
  all)
    (cd "${repo_root}/app" && flutter test "$concurrency" && run_again_in_berlin)
    package_tests
    ;;
  app)
    (cd "${repo_root}/app" && app_shard)
    ;;
  packages)
    (cd "${repo_root}/app" && run_again_in_berlin)
    package_tests
    ;;
esac
