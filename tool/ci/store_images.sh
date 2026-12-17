#!/usr/bin/env bash
set -euo pipefail
token="${GH_TOKEN:-}"
unset GH_TOKEN
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tool/ci/release_lib.sh
source "${repo_root}/tool/ci/release_lib.sh"
cd "$repo_root"

[[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REPOSITORY:-}" == "$OFFICIAL_REPOSITORY" &&
  "${GITHUB_REPOSITORY_ID:-}" == "$OFFICIAL_REPOSITORY_ID" && "${GITHUB_REF:-}" == refs/heads/main &&
  -n "$token" && -z "$(git status --porcelain)" ]] || exit 1

python3 -I tool/ci/store_images.py
python3 -I tool/check_store_metadata.py --strict
git add -- fastlane/screenshots fastlane/metadata/android
if git diff --cached --quiet; then
  echo "The screenshots already match main."
  exit 0
fi
branch="screenshots/$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
title="chore(store): refresh iOS and Android screenshots"
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit -m "$title"
GH_TOKEN="$token" git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
  push origin "HEAD:refs/heads/$branch"
GH_TOKEN="$token" gh pr create --base main --head "$branch" --title "$title" --body \
  'Review the English and German phone and tablet images for clipped text, overlays, dates and correct screens. The home-screen widgets are still captured manually. Approve the workflow runs if prompted. After merging, run Store listing on main.'
