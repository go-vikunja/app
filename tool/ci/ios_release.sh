#!/usr/bin/env bash
# The iOS build of a release tag for TestFlight (docs/releasing.md; decision
# log: Releases). By hand on a Mac it builds the IPA with the version from the
# tag, signs it automatically for the team in DEVELOPMENT_TEAM, checks it and
# uploads it to App Store Connect with an API key. With --archive, GitHub's job
# build-ios, it builds the archive without any key, signs it ad hoc with the
# committed entitlements, checks it and packs it with ios-release.env into
# build/release/ios/, which ios_publish.sh signs for the App Store and uploads
# in the job publish-ios.
#
# Usage: tool/ci/ios_release.sh [--archive] [--tag TAG] [--dry-run]
#
# --dry-run builds the archive unsigned (--no-codesign), runs the same checks
# with warnings in place of failures, and stops before the export and the
# upload, with --archive after packing; the tag defaults to v<the pubspec's
# version name>. On GitHub Actions --archive is a dry run unless it is a tag
# run of go-vikunja/app, and the release by hand runs only as --dry-run;
# elsewhere --archive runs only as --dry-run.
#
# Environment (docs/releasing.md), by hand only: DEVELOPMENT_TEAM, the Apple
# team id; VIKUNJA_APP_ASC_KEY_ID, VIKUNJA_APP_ASC_ISSUER_ID and
# VIKUNJA_APP_ASC_KEY_FILE, the App Store Connect API key's id, its issuer id
# and the path of its .p8 file. --archive refuses these and the keys of
# ios_publish.sh. Both: VIKUNJA_APP_SOURCE_CODE_URL, the repository's URL
# (default: the repository of the GitHub run, else
# https://github.com/go-vikunja/app), whose tree at the tag the build links as
# its source; VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN, a patch release's tag that
# may go without every German text (release_lib.sh);
# VIKUNJA_APP_SKIP_WEBSITE_CHECK, true for a release without the check of the
# pages on vikunja.io (check_website_pages in release_lib.sh);
# VIKUNJA_APP_SENTRY_DSN, the opt-in crash reports' Sentry DSN, without
# which the build has none, on sentry.io (check_sentry_dsn in release_lib.sh),
# never printed.
set -euo pipefail
# Out of the environment into unexported copies before anything runs: only
# altool gets the API key, never the build's hooks and script phases.
asc_key_id="${VIKUNJA_APP_ASC_KEY_ID:-}"
asc_issuer_id="${VIKUNJA_APP_ASC_ISSUER_ID:-}"
key_file="${VIKUNJA_APP_ASC_KEY_FILE:-}"
keys_set=()
for name in VIKUNJA_APP_ASC_KEY_ID VIKUNJA_APP_ASC_ISSUER_ID VIKUNJA_APP_ASC_KEY_FILE VIKUNJA_APP_ASC_KEY_P8 \
  VIKUNJA_APP_IOS_CERTIFICATE_BASE64 VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD VIKUNJA_APP_IOS_APP_PROFILE_BASE64 \
  VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64; do
  if [[ -n "${!name:-}" ]]; then
    keys_set+=("$name")
  fi
  unset "$name"
done

# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tool/ci/release_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/release_lib.sh"
cd "$repo_root"

usage() {
  echo "usage: tool/ci/ios_release.sh [--archive] [--tag TAG] [--dry-run]" >&2
  exit 2
}

tag=""
dry_run=0
archive_only=0
while (($# > 0)); do
  case "$1" in
    --tag)
      (($# >= 2)) || usage
      tag="$2"
      shift 2
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    --archive)
      archive_only=1
      shift
      ;;
    *) usage ;;
  esac
done

if [[ "$(uname -s)" != Darwin ]]; then
  echo "error: the iOS release needs a Mac with Xcode" >&2
  exit 1
fi

on_github=0
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  on_github=1
fi
if ((archive_only && ${#keys_set[@]} > 0)); then
  echo "error: --archive builds without keys, but ${keys_set[*]} is set: unset it" >&2
  exit 1
fi
if ((!archive_only && !dry_run && on_github)); then
  echo "error: on GitHub Actions the iOS release is ios_release.sh --archive and ios_publish.sh, which keep the" \
    "keys out of the build: pass --archive or --dry-run" >&2
  exit 2
fi
if ((archive_only && !dry_run && !on_github)); then
  echo "error: outside GitHub Actions, --archive is a dry run only: pass --dry-run" >&2
  exit 2
fi

if [[ -z "$tag" ]]; then
  if ((dry_run)); then
    tag="v$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' app/pubspec.yaml)"
  else
    echo "error: no tag: pass --tag" >&2
    exit 2
  fi
fi

version="$(python3 -I tool/ci/release_version.py "$tag")"
build_name="$(sed -n 's/^IOS_BUILD_NAME=//p' <<<"$version")"
build_number="$(sed -n 's/^IOS_BUILD_NUMBER=//p' <<<"$version")"
channel="$(sed -n 's/^CHANNEL=//p' <<<"$version")"
echo "iOS release ${tag}: version ${build_name}, build ${build_number}, ${channel}"

not_releasable=()
# Fails the real run; a warning and a reason in the dry run.
refuse() {
  if ((dry_run)); then
    echo "warning (dry run): $1" >&2
    not_releasable+=("$2")
  else
    echo "error: $1" >&2
    exit 1
  fi
}

if ((archive_only && on_github)); then
  if ! official_release_run; then
    dry_run=1
    refuse "${NOT_OFFICIAL_REASON}: this build is a dry run" "$NOT_OFFICIAL_REASON"
  elif [[ "${GITHUB_REF_NAME:-}" != "$tag" ]]; then
    echo "error: GITHUB_REF_NAME (${GITHUB_REF_NAME:-unset}) is not ${tag}" >&2
    exit 1
  fi
fi

use_selected_xcode
setup_flutter
flutter_version="$(flutter --version --machine 2>/dev/null | sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p' || true)"
if [[ "$flutter_version" != "$FLUTTER_VERSION" ]]; then
  refuse "Flutter ${flutter_version:-of unknown version} found, tool/ci/pins.sh pins ${FLUTTER_VERSION}" \
    "Flutter ${flutter_version:-unknown}"
fi

# The build has to be the source the link names.
tag_commit="$(git rev-parse -q --verify "refs/tags/${tag}^{commit}" || true)"
if [[ -z "$tag_commit" ]]; then
  refuse "there is no tag ${tag} in this repository" "no tag ${tag}"
elif [[ "$tag_commit" != "$(git rev-parse HEAD)" ]]; then
  refuse "HEAD is not ${tag}: git checkout ${tag}" "HEAD is not ${tag}"
fi
if [[ -n "$(git status --porcelain)" ]]; then
  refuse "the working tree has changes or untracked files (git status)" "uncommitted changes"
fi

default_repository=https://github.com/go-vikunja/app
if ((on_github)); then
  default_repository="${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}"
fi
source_repository="${VIKUNJA_APP_SOURCE_CODE_URL:-$default_repository}"
source_repository="${source_repository%/}"
if [[ "$source_repository" != https://?* ]]; then
  refuse "the source repository (${source_repository:-empty}) is not an https URL: set VIKUNJA_APP_SOURCE_CODE_URL" \
    "source URL"
fi
source_url="${source_repository}/tree/${tag}"
if ((dry_run && !on_github)); then
  echo "Would check that ${source_url} opens signed out."
  check_website_pages --would
else
  status="$(curl --silent --max-time 30 --output /dev/null --write-out '%{http_code}' --retry 3 "$source_url" || true)"
  if [[ "$status" != 200 ]]; then
    refuse "${source_url} answered ${status} signed out: the source link must open for everyone" \
      "source not public"
  fi
  check_website_pages
fi

team=""
if ((!archive_only)); then
  team="${DEVELOPMENT_TEAM:-}"
  if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    refuse "DEVELOPMENT_TEAM is not a team id (ten capital letters and digits)" "no team id"
    team=TEAMID0000
  fi
  for pair in "VIKUNJA_APP_ASC_KEY_ID=${asc_key_id}" "VIKUNJA_APP_ASC_ISSUER_ID=${asc_issuer_id}" \
    "VIKUNJA_APP_ASC_KEY_FILE=${key_file}"; do
    if [[ -z "${pair#*=}" ]]; then
      refuse "${pair%%=*} is not set" "no ${pair%%=*}"
    fi
  done
  if [[ -n "$key_file" ]]; then
    if [[ ! -f "$key_file" || ! -r "$key_file" ]]; then
      refuse "VIKUNJA_APP_ASC_KEY_FILE does not name a readable file" "API key unreadable"
    elif ((0$(stat -L -f %Lp "$key_file") & 077)); then
      refuse "VIKUNJA_APP_ASC_KEY_FILE can be read by other users: chmod 600 it" "API key readable by others"
    fi
  fi
fi
check_german "$tag"
check_sentry_dsn

icon=app/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png
icon_info="$(sips -g pixelWidth -g pixelHeight -g hasAlpha -g space -g profile "$icon")"
icon_value() {
  sed -n "s/^ *$1: //p" <<<"$icon_info"
}
icon_profile="$(icon_value profile)"
if [[ "$(icon_value pixelWidth)x$(icon_value pixelHeight)" != 1024x1024 || "$(icon_value hasAlpha)" != no ||
  "$(icon_value space)" != RGB || ("$icon_profile" != '<nil>' && "$icon_profile" != *sRGB*) ]]; then
  echo "$icon_info" >&2
  echo "error: the App Store icon must be 1024 x 1024 sRGB without an alpha channel: run branding/build-icons.sh" \
    "and flutter_launcher_icons (docs/development.md, Generated code)" >&2
  exit 1
fi

work="$(release_work_dir)"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM

if ((!archive_only)); then
  write_ios_export_options "${work}/ExportOptions.plist" "$team"
fi

(cd app && flutter test --run-skipped --tags release --dart-define=SOURCE_CODE_URL="$source_url")

archive=app/build/ios/archive/Runner.xcarchive
ipa_dir=app/build/ios/ipa
rm -rf "$archive" "$ipa_dir"
build=(flutter build ipa --release --build-name="$build_name" --build-number="$build_number"
  --dart-define=SOURCE_CODE_URL="$source_url" --dart-define=VIKUNJA_APP_SENTRY_DSN="${VIKUNJA_APP_SENTRY_DSN:-}")
if ((archive_only || dry_run)); then
  (cd app && "${build[@]}" --no-codesign)
else
  (cd app && FLUTTER_XCODE_DEVELOPMENT_TEAM="$team" FLUTTER_XCODE_CODE_SIGN_STYLE=Automatic \
    "${build[@]}" --export-options-plist="${work}/ExportOptions.plist")
fi

applications="${archive}/Products/Applications"
app_bundle="${applications}/Runner.app"
extension="${app_bundle}/PlugIns/VikunjaWidgets.appex"
plist_value() {
  plutil -extract "$2" raw -o - "$1/Info.plist" 2>/dev/null || echo "<missing>"
}
for bundle in "$app_bundle" "$extension"; do
  if [[ ! -d "$bundle" ]]; then
    echo "error: ${bundle} was not built" >&2
    exit 1
  fi
  short="$(plist_value "$bundle" CFBundleShortVersionString)"
  number="$(plist_value "$bundle" CFBundleVersion)"
  if [[ "$short" != "$build_name" || "$number" != "$build_number" ]]; then
    echo "error: $(basename "$bundle") has version ${short} (${number}), the tag ${build_name} (${build_number})" >&2
    exit 1
  fi
done
if [[ "$(plist_value "$app_bundle" ITSAppUsesNonExemptEncryption)" != false ]]; then
  echo "error: Runner.app does not declare ITSAppUsesNonExemptEncryption false" >&2
  exit 1
fi
for pair in "${app_bundle}:app/ios/Runner" "${extension}:app/ios/VikunjaWidgets"; do
  built="${pair%%:*}/PrivacyInfo.xcprivacy"
  source="${pair#*:}/PrivacyInfo.xcprivacy"
  if [[ ! -f "$built" ]] ||
    [[ "$(plutil -convert json -o - "$built")" != "$(plutil -convert json -o - "$source")" ]]; then
    echo "error: ${built} is missing or differs from ${source}: run ruby tool/add_widget_extension.rb" >&2
    exit 1
  fi
done
apis_declared=""
if python3 -I tool/ci/required_reason_apis.py "$app_bundle"; then
  apis_declared=" and every required-reason API their binaries use"
else
  refuse "a binary uses a required-reason API that no privacy manifest declares (above): App Store Connect refuses such a build" \
    "undeclared required-reason API"
fi
python3 -I tool/ci/ios_notices.py "$app_bundle"
echo "Verified: Runner.app and VikunjaWidgets.appex ${build_name} (${build_number}), their privacy manifests${apis_declared}," \
  "ITSAppUsesNonExemptEncryption false, the 1024 icon, the licence notices."

if ((archive_only)); then
  # The export signs each bundle with the entitlements of its signature, so an
  # unsigned archive would lose the App Group. Ad hoc needs no key; inner code
  # first, since a bundle's seal covers what it contains.
  while IFS= read -r -d '' code; do
    codesign --force --sign - --timestamp=none "$code"
  done < <(find "$app_bundle" \( -name '*.framework' -o -name '*.dylib' \) -print0 -prune)
  codesign --force --sign - --timestamp=none --entitlements app/ios/VikunjaWidgets/VikunjaWidgets.entitlements \
    "$extension"
  codesign --force --sign - --timestamp=none --entitlements app/ios/Runner/Runner.entitlements "$app_bundle"
  check_ios_archived_entitlements "$applications" "$work"
  echo "Signed ad hoc: Runner.app and VikunjaWidgets.appex with their committed entitlements."

  rm -rf "$release_ios_dir"
  mkdir -p "$release_ios_dir"
  # A workflow artifact keeps no file modes; the zip of ditto does.
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$archive" "${release_ios_dir}/Runner.xcarchive.zip"
  python3 -I tool/ci/ios_signing.py archive "${release_ios_dir}/Runner.xcarchive.zip"
  reasons="$(printf '%s; ' ${not_releasable[@]+"${not_releasable[@]}"})"
  cat >"${release_ios_dir}/ios-release.env" <<ENV
TAG=${tag}
BUILD_NAME=${build_name}
BUILD_NUMBER=${build_number}
COMMIT=$(git rev-parse HEAD)
ARCHIVE_SHA256=$(sha256_of "${release_ios_dir}/Runner.xcarchive.zip")
DRY_RUN=${dry_run}
NOT_RELEASABLE=${reasons%; }
ENV
  cat "${release_ios_dir}/ios-release.env"
  exit 0
fi

if ((dry_run)); then
  echo
  echo "Would export the archive with these options (teamID from DEVELOPMENT_TEAM):"
  cat "${work}/ExportOptions.plist"
  echo "and upload the IPA from ${ipa_dir} with xcrun altool --upload-package and the VIKUNJA_APP_ASC_* key."
  reasons="$(printf '%s, ' "unsigned build" ${not_releasable[@]+"${not_releasable[@]}"})"
  echo "DRY RUN: NOT RELEASABLE (${reasons%, })"
  exit 0
fi

# flutter build ipa reports success even when the export fails.
ipa="$(ios_exported_ipa "$ipa_dir")"
echo "IPA: $(sha256_of "$ipa")  ${ipa}"
# Without ios=: automatic signing takes any Apple Distribution certificate of
# the team that this Mac or the Xcode account has, Apple's cloud-managed one
# included, not the one publish-ios imports.
check_ios_ipa_signed "$ipa" "$team" "$work"

xcrun altool --upload-package "$ipa" --api-key "$asc_key_id" --api-issuer "$asc_issuer_id" --p8-file-path "$key_file"
echo "Uploaded ${build_name} (${build_number}) to App Store Connect; it appears in TestFlight once processed."
