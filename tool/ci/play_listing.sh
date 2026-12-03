#!/usr/bin/env bash
# The workflow "Store listing" (.github/workflows/store-listing.yaml): the Play
# store listing of fastlane/metadata/android and branding/png up to Google
# Play through tool/ci/play_listing.py (decision log: Releases). Only a run on
# main of go-vikunja/app on GitHub Actions uploads; upload --dry-run prints
# what it would send.
#
# Usage: tool/ci/play_listing.sh scope|upload [--dry-run]
#
#   scope   OUTSIDE_STORE_LISTING_ENVIRONMENT=true|false: whether
#           VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON is a repository or
#           organisation secret (job secret-scope)
#   upload  VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON,
#           VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW (true: Play saves the
#           listing without sending it for review)
set -euo pipefail

# An unexported copy before any child process starts: only play_listing.py
# gets the key, as a file.
service_account="${VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON:-}"
unset VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON

# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tool/ci/release_lib.sh
source "${repo_root}/tool/ci/release_lib.sh"
cd "$repo_root"

usage() {
  echo "usage: tool/ci/play_listing.sh scope|upload [--dry-run]" >&2
  exit 2
}

fail() {
  echo "error: $*" >&2
  exit 1
}

dry_run=0
if (($# == 2)) && [[ "$1" == upload && "$2" == --dry-run ]]; then
  dry_run=1
elif (($# != 1)) || [[ "$1" != scope && "$1" != upload ]]; then
  usage
fi
step="$1"

# A job outside the environment store-listing sees only repository and
# organisation secrets: a key there is readable by any workflow pushed to any
# branch, not only by this workflow on main.
if [[ "$step" == scope ]]; then
  case "${OUTSIDE_STORE_LISTING_ENVIRONMENT:-}" in
    false)
      echo "The Play listing key is not readable outside the environment store-listing."
      exit 0
      ;;
    true)
      echo "::error title=Play listing key outside its environment::${GITHUB_REPOSITORY:-this repository} can read" \
        "VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON as a repository or organisation secret, so any workflow on" \
        "any branch can. Delete the repository secret of that name, or remove the repository from the access list" \
        "of the organisation secret; keep the key in the environment store-listing only (docs/releasing.md). The" \
        "upload waits until then."
      exit 1
      ;;
    *) fail "OUTSIDE_STORE_LISTING_ENVIRONMENT is ${OUTSIDE_STORE_LISTING_ENVIRONMENT:-unset}, not true or false" ;;
  esac
fi

not_sent="${VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW:-}"
if [[ -n "$not_sent" && "$not_sent" != true && "$not_sent" != false ]]; then
  fail "VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW (${not_sent}) is neither true nor false"
fi
arguments=()
if [[ "$not_sent" == true ]]; then
  arguments+=(--changes-not-sent-for-review)
fi
if [[ -n "${VIKUNJA_APP_PLAY_API_ROOT:-}" ]]; then
  arguments+=(--api-root "$VIKUNJA_APP_PLAY_API_ROOT")
fi

if ((dry_run)); then
  python3 -I tool/ci/play_listing.py ${arguments[@]+"${arguments[@]}"} --dry-run
  exit 0
fi

official_run() {
  [[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REPOSITORY:-}" == "$OFFICIAL_REPOSITORY" &&
    "${GITHUB_REPOSITORY_ID:-}" == "$OFFICIAL_REPOSITORY_ID" && "${GITHUB_REF:-}" == refs/heads/main ]]
}

if ! official_run; then
  fail "only a run on main of ${OFFICIAL_REPOSITORY} (id ${OFFICIAL_REPOSITORY_ID}) on GitHub Actions uploads" \
    "the listing (GITHUB_ACTIONS=${GITHUB_ACTIONS:-unset} GITHUB_REPOSITORY=${GITHUB_REPOSITORY:-unset}" \
    "GITHUB_REPOSITORY_ID=${GITHUB_REPOSITORY_ID:-unset} GITHUB_REF=${GITHUB_REF:-unset}); try upload --dry-run"
fi
if [[ -z "$service_account" ]]; then
  fail "VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON is empty: it is the secret of the environment store-listing" \
    "(docs/releasing.md)"
fi

work="$(release_work_dir)"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
(umask 077 && printf '%s' "$service_account" >"${work}/play-listing.json")
service_account=""
python3 -I tool/ci/play_listing.py ${arguments[@]+"${arguments[@]}"} --service-account-file "${work}/play-listing.json"
rm -f "${work}/play-listing.json"
