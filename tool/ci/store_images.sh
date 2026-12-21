#!/usr/bin/env bash
set -euo pipefail
token="${GH_TOKEN:-}"
unset GH_TOKEN
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tool/ci/release_lib.sh
source "${repo_root}/tool/ci/release_lib.sh"
cd "$repo_root"

fail() {
  echo "error: $*" >&2
  exit 1
}

[[ "${GITHUB_ACTIONS:-}" == true ]] || fail "Run this script in GitHub Actions."
[[ "${GITHUB_REPOSITORY:-}" == "$OFFICIAL_REPOSITORY" && "${GITHUB_REPOSITORY_ID:-}" == "$OFFICIAL_REPOSITORY_ID" ]] ||
  fail "Expected repository $OFFICIAL_REPOSITORY (id $OFFICIAL_REPOSITORY_ID)."
[[ "${GITHUB_REF:-}" == refs/heads/main ]] || fail "Run the screenshot workflow on main."
[[ -n "$token" ]] || fail "GH_TOKEN is required to open the screenshot pull request."
status="$(git status --porcelain)" || fail "Could not read the Git working tree status."
[[ -z "$status" ]] || fail "The working tree must be clean before staging screenshots."

python3 -I tool/ci/store_images.py
python3 -I tool/check_store_metadata.py --strict
git add -- fastlane/screenshots fastlane/metadata/android
if git diff --cached --quiet; then
  echo "The screenshots already match main."
  exit 0
fi
# One branch and one pull request: a later run replaces the images there.
branch=store-screenshots
title="chore(store): refresh iOS and Android screenshots"
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit -q -m "$title"

remote_git() {
  GH_TOKEN="$token" git -c credential.helper= -c 'credential.helper=!gh auth git-credential' "$@"
}

# Pushed unless the branch holds exactly these images on the same main, so the
# pull request's finished checks stay.
remote_head="$(remote_git ls-remote origin "refs/heads/$branch" | cut -f1)"
push=1
if [[ -n "$remote_head" ]]; then
  remote_git fetch -q --no-tags --depth=2 origin "+refs/heads/$branch:refs/remotes/origin/$branch"
  remote_base="$(git rev-parse -q --verify "refs/remotes/origin/$branch^" || true)"
  if [[ "$remote_base" == "$(git rev-parse HEAD^)" ]] && git diff --quiet "refs/remotes/origin/$branch" HEAD; then
    push=0
    echo "The branch $branch holds these screenshots on this main already: not pushed."
  fi
fi
if ((push)); then
  remote_git push -q --force-with-lease="refs/heads/$branch:$remote_head" origin "HEAD:refs/heads/$branch"
  echo "Pushed the screenshots to the branch $branch."
fi

open_pr="$(GH_TOKEN="$token" gh pr list --repo "$GITHUB_REPOSITORY" --head "$branch" --base main --state open \
  --json number,isCrossRepository --jq 'map(select(.isCrossRepository | not)) | .[0].number // ""')"
if [[ -n "$open_pr" ]]; then
  [[ "$open_pr" =~ ^[1-9][0-9]*$ ]] || fail "gh pr list gave no pull request number."
  echo "The pull request #$open_pr is open and shows the branch."
  exit 0
fi
GH_TOKEN="$token" gh pr create --repo "$GITHUB_REPOSITORY" --base main --head "$branch" --title "$title" --body \
  'Review the English and German phone and tablet images for clipped text, tap markers, other overlays, dates and correct screens. The home-screen widgets are still captured manually. Approve the workflow runs if prompted. After merging, run Store listing on main.'
