#!/usr/bin/env bash
# The CI job `contract`: the contract tests against the Vikunja test server of
# test_servers/docker-compose.yaml, which the runner's own Docker publishes on
# 127.0.0.1 (decision log: Servers). Locally the servers run in the developer's
# Docker and stay up, like tool/contract_tests.sh leaves them.
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

if (($# != 0)) && { (($# != 2)) || ! valid_shard "$1" "$2"; }; then
  echo "usage: tool/ci/contract.sh [shard shards]" >&2
  exit 2
fi

contract_files() {
  local reminders=test/contract/subscription_reminders_contract_test.dart
  # This suite waits for the real server cron. Give it the last app shard.
  if (( $2 > 1 )) && [[ -f "$reminders" ]]; then
    if (( $1 == $2 )); then
      echo "$reminders"
    else
      test_files_of_shard test/contract "$1" "$(($2 - 1))" "$reminders"
    fi
  else
    test_files_of_shard test/contract "$1" "$2"
  fi
}

contract_test() {
  local files=() file
  if (($# == 0)); then
    files=(test/contract)
  else
    while IFS= read -r file; do
      files+=("$file")
    done < <(contract_files "$1" "$2")
    if ((${#files[@]} == 0)); then
      echo "error: empty contract shard $1 of $2 in $PWD" >&2
      return 1
    fi
  fi
  VIKUNJA_CONTRACT=1 flutter test --no-pub "${flags[@]}" "${files[@]}"
}

compose_file="${repo_root}/test_servers/docker-compose.yaml"

if docker compose version >/dev/null 2>&1; then
  compose=(docker compose -f "$compose_file")
elif command -v docker-compose >/dev/null 2>&1; then
  compose=(docker-compose -f "$compose_file")
else
  echo "error: neither 'docker compose' nor 'docker-compose' is available" >&2
  exit 2
fi

cleanup() {
  local status=$?
  if ((status != 0)); then
    "${compose[@]}" ps --all || true
    "${compose[@]}" logs --no-color --timestamps || true
  fi
  exit "$status"
}
trap cleanup EXIT

"${compose[@]}" up -d --quiet-pull

setup_flutter
"${repo_root}/tool/wait_for_test_servers.sh"

# Every contract test lives in test/contract; naming it spares compiling the
# other test files only to skip them. Both suites run before a failure counts,
# so a run against an older release shows everything that fails
# (decision log: Servers). Without immediate transactions
# (VIKUNJA_APP_TEST_DATABASE_PATH) parallel writes fail, so the files run one at
# a time.
flags=(--tags contract)
if [[ -n "${VIKUNJA_APP_TEST_DATABASE_PATH:-}" ]]; then
  flags+=(--concurrency=1)
fi
failed=()
(cd "${repo_root}/packages/vikunja_api" && contract_test "$@") ||
  failed+=(vikunja_api)
# Upcoming is compared with the server's filter strings in this zone. One
# file at a time: the app's files have not been run in parallel since the
# test server stopped answering parallel writes with "database is locked".
flags=(--tags contract --concurrency=1)
(cd "${repo_root}/app" && TZ=Europe/Berlin contract_test "$@") ||
  failed+=(app)
if ((${#failed[@]})); then
  echo "error: the contract tests of ${failed[*]} failed" >&2
  exit 1
fi
