#!/usr/bin/env bash
# Commits a release's version bump and Play changelogs, tags it and pushes both
# (docs/releasing.md#cutting-a-release). Only from a main that is pushed and
# green: a tag whose CI fails is never reused.
#
# Usage: tool/ci/prepare_release.sh VERSION
#
# VERSION is MAJOR.MINOR.PATCH or MAJOR.MINOR.PATCH-beta.N. A missing changelog
# starts as a copy of the previous version code's; an existing one is kept.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

if (($# != 1)); then
  echo "usage: tool/ci/prepare_release.sh VERSION" >&2
  exit 2
fi
version="${1#v}"
tag="v${version}"
pubspec=app/pubspec.yaml
metadata=fastlane/metadata/android

# A stand-in pubspec, so a bad version fails before any file changes.
release="$(python3 -I tool/ci/release_version.py "$tag" --pubspec <(echo "version: ${version}"))"
code="$(sed -n 's/^BUILD_NUMBER=//p' <<<"$release")"

if [[ -n "$(git ls-remote --tags origin "refs/tags/${tag}")" ]] ||
  git rev-parse --quiet --verify "refs/tags/${tag}" >/dev/null; then
  echo "error: ${tag} exists already; a release tag is never reused" >&2
  exit 1
fi
if ! git diff --quiet HEAD -- "$pubspec"; then
  echo "error: ${pubspec} has uncommitted changes" >&2
  exit 1
fi
git fetch --quiet origin main
head="$(git rev-parse HEAD)"
if [[ "$(git branch --show-current)" != main || "$head" != "$(git rev-parse FETCH_HEAD)" ]]; then
  echo "error: not on main, or main differs from origin/main" >&2
  exit 1
fi
ci="$(gh run list --workflow ci.yaml --branch main --event push --commit "$head" --limit 1 \
  --json status,conclusion --jq '.[0] | if . == null then "missing" elif .status != "completed" then .status else .conclusion end')"
if [[ "$ci" != success ]]; then
  echo "error: CI of ${head} on main is ${ci}, not success" >&2
  exit 1
fi

previous=0
for file in "$metadata"/en-US/changelogs/*.txt; do
  candidate="$(basename "$file" .txt)"
  if ((candidate < code && candidate > previous)); then
    previous="$candidate"
  fi
done

changelogs=()
for directory in "$metadata"/*/changelogs; do
  changelog="${directory}/${code}.txt"
  if [[ ! -f "$changelog" ]]; then
    cp "${directory}/${previous}.txt" "$changelog"
    echo "Copied ${previous}.txt to ${changelog}"
  fi
  changelogs+=("$changelog")
done
python3 -I tool/check_store_metadata.py

# -i.bak: the one form both BSD and GNU sed take.
sed -i.bak "s/^version:.*/version: ${version}+1/" "$pubspec"
rm "${pubspec}.bak"
python3 -I tool/ci/release_version.py "$tag"

git add -- "$pubspec" "${changelogs[@]}"
git commit -m "chore: release ${version}" -- "$pubspec" "${changelogs[@]}"
git tag -a "$tag" -m "Vikunja app ${version}"
git push --atomic origin main "refs/tags/${tag}"
echo "Pushed ${tag}. Approve publish and publish-ios in its Release run."
