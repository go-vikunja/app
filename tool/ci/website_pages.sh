#!/usr/bin/env bash
# The weekly workflow "Website pages": fails while a page of
# RELEASE_WEBSITE_PAGES does not open signed out, naming each one, so that a
# vikunja.io page gone after a release does not wait for the next release's
# check (decision log: Releases). It ignores VIKUNJA_APP_SKIP_WEBSITE_CHECK,
# the release's switch: this run publishes nothing and only reports.
set -euo pipefail
# shellcheck source=tool/ci/release_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/release_lib.sh"

failed=0
refuse() {
  echo "error: $1" >&2
  if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    echo "::error title=Website page does not open::$1"
  fi
  failed=1
}

fetch_website_pages
if ((failed)); then
  exit 1
fi
