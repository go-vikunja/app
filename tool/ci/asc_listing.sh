#!/usr/bin/env bash
# The App Store job of the workflow "Store listing"
# (.github/workflows/store-listing.yaml): the App Store listing of
# fastlane/metadata and fastlane/screenshots up to App Store Connect through
# tool/ci/asc_listing.py (decision log: Releases). Only a run on main of
# go-vikunja/app on GitHub Actions uploads; upload --dry-run prints what it
# would compare.
#
# Usage: tool/ci/asc_listing.sh scope|upload [--dry-run]
#
#   scope   OUTSIDE_STORE_LISTING_ENVIRONMENT=true|false: whether
#           VIKUNJA_APP_ASC_LISTING_KEY_P8 is a repository or organisation
#           secret (job secret-scope)
#   upload  VIKUNJA_APP_ASC_LISTING_KEY_ID, VIKUNJA_APP_ASC_LISTING_ISSUER_ID,
#           VIKUNJA_APP_ASC_LISTING_KEY_P8 (the content of AuthKey_<id>.p8)
set -euo pipefail

# Unexported copies before any child process starts: only asc_listing.py
# gets the key, as a file.
key_id="${VIKUNJA_APP_ASC_LISTING_KEY_ID:-}"
issuer_id="${VIKUNJA_APP_ASC_LISTING_ISSUER_ID:-}"
key_p8="${VIKUNJA_APP_ASC_LISTING_KEY_P8:-}"
unset VIKUNJA_APP_ASC_LISTING_KEY_ID VIKUNJA_APP_ASC_LISTING_ISSUER_ID VIKUNJA_APP_ASC_LISTING_KEY_P8

# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tool/ci/release_lib.sh
source "${repo_root}/tool/ci/release_lib.sh"
cd "$repo_root"

usage() {
  echo "usage: tool/ci/asc_listing.sh scope|upload [--dry-run]" >&2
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

if [[ "$step" == scope ]]; then
  case "${OUTSIDE_STORE_LISTING_ENVIRONMENT:-}" in
    false)
      echo "The App Store listing key is not readable outside the environment store-listing."
      exit 0
      ;;
    true)
      echo "::error title=App Store listing key outside its environment::${GITHUB_REPOSITORY:-this repository}" \
        "can read VIKUNJA_APP_ASC_LISTING_KEY_P8 as a repository or organisation secret, so any workflow on any" \
        "branch can. Delete the repository secret of that name, or remove the repository from the access list of" \
        "the organisation secret; keep the key in the environment store-listing only (docs/releasing.md). The" \
        "upload waits until then."
      exit 1
      ;;
    *) fail "OUTSIDE_STORE_LISTING_ENVIRONMENT is ${OUTSIDE_STORE_LISTING_ENVIRONMENT:-unset}, not true or false" ;;
  esac
fi

arguments=()
if [[ -n "${VIKUNJA_APP_ASC_API_ROOT:-}" ]]; then
  arguments+=(--api-root "$VIKUNJA_APP_ASC_API_ROOT")
fi

if ((dry_run)); then
  python3 -I tool/ci/asc_listing.py ${arguments[@]+"${arguments[@]}"} --dry-run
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
missing=()
[[ -n "$key_id" ]] || missing+=(VIKUNJA_APP_ASC_LISTING_KEY_ID)
[[ -n "$issuer_id" ]] || missing+=(VIKUNJA_APP_ASC_LISTING_ISSUER_ID)
[[ -n "$key_p8" ]] || missing+=(VIKUNJA_APP_ASC_LISTING_KEY_P8)
if ((${#missing[@]})); then
  fail "${missing[*]} empty: they are secrets of the environment store-listing (docs/releasing.md)"
fi

work="$(release_work_dir)"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
(umask 077 && printf '%s\n' "$key_p8" >"${work}/AuthKey.p8")
key_p8=""
python3 -I tool/ci/asc_listing.py ${arguments[@]+"${arguments[@]}"} --key-id "$key_id" --issuer-id "$issuer_id" \
  --key-file "${work}/AuthKey.p8"
rm -f "${work}/AuthKey.p8"
