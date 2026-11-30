#!/usr/bin/env bash
# The TestFlight upload of the job publish-ios in .github/workflows/release.yaml
# (docs/releasing.md; decision log: Releases): signs the archive that
# ios_release.sh --archive packed in the job build-ios for the App Store,
# checks the IPA and uploads it to App Store Connect. Only this repository's
# scripts and Apple's tools run here, never Flutter, Dart or the Xcode build,
# so that no third-party code meets the keys, as on Android.
#
# Usage: tool/ci/ios_publish.sh [--tag TAG] [--dry-run]
#
# Reads build/release/ios. Uploads only in a tag run of go-vikunja/app on a
# GitHub-hosted runner, the only place where it may change the keychain search
# list and install profiles; --dry-run checks the archive and the values that
# are set, prints what it would do and changes nothing. The tag defaults to
# the archive's.
#
# Environment (docs/releasing.md), none of it printed:
# VIKUNJA_APP_IOS_CERTIFICATE_BASE64 and VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD,
# the Apple Distribution certificate and its private key as a base64 .p12 and
# its password, the certificate's SHA-256 committed as ios= in
# release_certificates.txt; VIKUNJA_APP_IOS_APP_PROFILE_BASE64 and
# VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64, the App Store profiles of
# io.vikunja.app and io.vikunja.app.widgets in base64, whose team signs;
# VIKUNJA_APP_ASC_KEY_ID, VIKUNJA_APP_ASC_ISSUER_ID and VIKUNJA_APP_ASC_KEY_P8,
# the App Store Connect API key's id, its issuer id and the content of its
# AuthKey_<id>.p8, which is written to a file of its own only for the upload.
set -euo pipefail
# Unexported copies before any child process starts: only security gets the
# certificate, only altool the API key.
asc_key_id="${VIKUNJA_APP_ASC_KEY_ID:-}"
asc_issuer_id="${VIKUNJA_APP_ASC_ISSUER_ID:-}"
key_p8="${VIKUNJA_APP_ASC_KEY_P8:-}"
certificate_base64="${VIKUNJA_APP_IOS_CERTIFICATE_BASE64:-}"
certificate_password="${VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD:-}"
app_profile_base64="${VIKUNJA_APP_IOS_APP_PROFILE_BASE64:-}"
widgets_profile_base64="${VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64:-}"
unset VIKUNJA_APP_ASC_KEY_ID VIKUNJA_APP_ASC_ISSUER_ID VIKUNJA_APP_ASC_KEY_P8 \
  VIKUNJA_APP_IOS_CERTIFICATE_BASE64 VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD \
  VIKUNJA_APP_IOS_APP_PROFILE_BASE64 VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64

# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tool/ci/release_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/release_lib.sh"
cd "$repo_root"

usage() {
  echo "usage: tool/ci/ios_publish.sh [--tag TAG] [--dry-run]" >&2
  exit 2
}

fail() {
  echo "error: $*" >&2
  exit 1
}

tag=""
dry_run=0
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
    *) usage ;;
  esac
done

if [[ "$(uname -s)" != Darwin ]]; then
  fail "the iOS release needs a Mac with Xcode"
fi
if ((!dry_run)) && ! { official_release_run && on_ci_runner; }; then
  fail "${NOT_OFFICIAL_REASON}, or not on a GitHub-hosted runner: pass --dry-run"
fi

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

env_file="${release_ios_dir}/ios-release.env"
zip="${release_ios_dir}/Runner.xcarchive.zip"
value() {
  release_env_value "$env_file" "$1"
}
archived_tag="$(value TAG)"
tag="${tag:-$archived_tag}"
if [[ "$archived_tag" != "$tag" ]]; then
  fail "${env_file}: the archive is of ${archived_tag:-no tag}, not of ${tag}"
fi
if ((!dry_run)) && [[ "${GITHUB_REF_NAME:-}" != "$tag" ]]; then
  fail "GITHUB_REF_NAME (${GITHUB_REF_NAME:-unset}) is not ${tag}"
fi
version="$(python3 -I tool/ci/release_version.py "$tag")"
build_name="$(sed -n 's/^IOS_BUILD_NAME=//p' <<<"$version")"
build_number="$(sed -n 's/^IOS_BUILD_NUMBER=//p' <<<"$version")"
if [[ "$(value BUILD_NAME)" != "$build_name" || "$(value BUILD_NUMBER)" != "$build_number" ]]; then
  fail "${env_file}: BUILD_NAME and BUILD_NUMBER are not ${tag}'s ${build_name} (${build_number})"
fi
echo "TestFlight upload of ${tag}: version ${build_name}, build ${build_number}"

head_commit="$(git rev-parse HEAD)"
if [[ "$(value COMMIT)" != "$head_commit" ]]; then
  fail "${env_file}: the archive was built from $(value COMMIT), the checkout is ${head_commit}"
fi
# A checkout by hand; in a tag run actions/checkout makes the tag HEAD, so a
# moved tag shows only on GitHub (check_remote_tag).
if [[ "$(git rev-parse -q --verify "refs/tags/${tag}^{commit}" || true)" != "$head_commit" ]]; then
  refuse "the checkout ${head_commit} is not ${tag}" "HEAD is not ${tag}"
fi
if [[ ! -f "$zip" ]] || [[ "$(sha256_of "$zip")" != "$(value ARCHIVE_SHA256)" ]]; then
  fail "${zip} is missing or does not have the SHA-256 that ARCHIVE_SHA256 in ${env_file} records"
fi
archived_reasons="$(value NOT_RELEASABLE)"
if [[ "$(value DRY_RUN)" != 0 || -n "$archived_reasons" ]]; then
  refuse "the archive was built in a dry run (${archived_reasons:-DRY_RUN is $(value DRY_RUN)})" \
    "archive not releasable${archived_reasons:+: ${archived_reasons}}"
fi

use_selected_xcode
work="$(release_work_dir)"
keychain=""
search_list=()
search_list_changed=0
installed_profiles=()

remove_signing() {
  local profile
  if ((search_list_changed)); then
    security list-keychains -d user -s ${search_list[@]+"${search_list[@]}"} || true
    search_list_changed=0
  fi
  if [[ -n "$keychain" ]]; then
    security delete-keychain "$keychain" 2>/dev/null || true
    keychain=""
  fi
  for profile in ${installed_profiles[@]+"${installed_profiles[@]}"}; do
    rm -f "$profile"
  done
  installed_profiles=()
}

cleanup() {
  remove_signing
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The build's code made the archive: unpacked only as checked, folders and
# files in Runner.xcarchive, in a folder of their own beside the keys.
unpacked="${work}/unpacked"
python3 -I tool/ci/ios_signing.py unpack "$zip" "$unpacked"
archive="${unpacked}/Runner.xcarchive"
python3 -I tool/ci/ios_signing.py products "$archive"
applications="${archive}/Products/Applications"
plist_value() {
  plutil -extract "$2" raw -o - "$1/Info.plist" 2>/dev/null || echo "<missing>"
}
for bundle in "${applications}/Runner.app" "${applications}/Runner.app/PlugIns/VikunjaWidgets.appex"; do
  if [[ "$(plist_value "$bundle" CFBundleShortVersionString)" != "$build_name" ||
    "$(plist_value "$bundle" CFBundleVersion)" != "$build_number" ]]; then
    fail "$(basename "$bundle") in the archive is not ${build_name} (${build_number})"
  fi
done
check_ios_archived_entitlements "$applications" "$work"
echo "Verified: the archive of ${head_commit}, Runner.app its only product, its Runner.app and VikunjaWidgets.appex" \
  "${build_name} (${build_number}) signed ad hoc with their committed entitlements."

certificates_file=tool/ci/release_certificates.txt
committed_certificate="$(sed -n 's/^ios=//p' "$certificates_file" | sed -n 1p)"
if [[ -z "$committed_certificate" ]]; then
  refuse "commit the Apple Distribution certificate's SHA-256 as ios= in ${certificates_file} (docs/releasing.md)" \
    "no committed iOS certificate"
elif [[ ! "$committed_certificate" =~ ^[0-9a-f]{64}$ ]]; then
  fail "${certificates_file}: ios=${committed_certificate} is not a SHA-256 in lowercase hex without colons"
fi
for pair in "VIKUNJA_APP_IOS_CERTIFICATE_BASE64=${certificate_base64:+set}" \
  "VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD=${certificate_password:+set}" \
  "VIKUNJA_APP_IOS_APP_PROFILE_BASE64=${app_profile_base64:+set}" \
  "VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64=${widgets_profile_base64:+set}" \
  "VIKUNJA_APP_ASC_KEY_ID=${asc_key_id:+set}" "VIKUNJA_APP_ASC_ISSUER_ID=${asc_issuer_id:+set}" \
  "VIKUNJA_APP_ASC_KEY_P8=${key_p8:+set}"; do
  if [[ -z "${pair#*=}" ]]; then
    refuse "${pair%%=*} is not set in the environment release" "no ${pair%%=*}"
  fi
done
if [[ -n "$key_p8" && "$key_p8" != *"-----BEGIN PRIVATE KEY-----"*"-----END PRIVATE KEY-----"* ]]; then
  refuse "VIKUNJA_APP_ASC_KEY_P8 is not the content of an AuthKey_<id>.p8 file" "API key malformed"
fi

# name, secret, bundle id, committed entitlements, base64 profile: sets
# profile_uuid and profile_team, both empty unless the profile fits.
read_profile() {
  local profile="${work}/$1.mobileprovision" info
  profile_uuid=""
  profile_team=""
  if [[ -z "$5" ]]; then
    return 0
  elif ! printf '%s' "$5" | python3 -I tool/ci/ios_signing.py decode "$profile"; then
    refuse "$2 is not base64" "$2 malformed"
  elif ! security cms -D -i "$profile" -o "${work}/$1.plist" 2>/dev/null; then
    refuse "$2 is not a provisioning profile" "$2 malformed"
  elif ! info="$(python3 -I tool/ci/ios_signing.py profile "${work}/$1.plist" "$3" "$4" \
    ${committed_certificate:+"$committed_certificate"})"; then
    refuse "$2 is no App Store profile that fits (above)" "$2 does not fit"
  else
    profile_uuid="$(sed -n 's/^UUID=//p' <<<"$info")"
    profile_team="$(sed -n 's/^TEAM=//p' <<<"$info")"
    echo "$2: the App Store profile ${profile_uuid} of the team ${profile_team} for $3," \
      "valid until $(sed -n 's/^EXPIRES=//p' <<<"$info")"
  fi
}

read_profile app VIKUNJA_APP_IOS_APP_PROFILE_BASE64 io.vikunja.app app/ios/Runner/Runner.entitlements \
  "$app_profile_base64"
app_profile="$profile_uuid"
team="$profile_team"
read_profile widgets VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64 io.vikunja.app.widgets \
  app/ios/VikunjaWidgets/VikunjaWidgets.entitlements "$widgets_profile_base64"
widgets_profile="$profile_uuid"
unset app_profile_base64 widgets_profile_base64
if [[ -n "$team" && -n "$profile_team" && "$profile_team" != "$team" ]]; then
  refuse "the profiles belong to two teams, ${team} and ${profile_team}" "profiles of two teams"
fi
team="${team:-$profile_team}"

export_options="${work}/ExportOptions.plist"
write_ios_export_options "$export_options" "${team:-TEAMID0000}" "${app_profile:-APP_PROFILE_UUID}" \
  "${widgets_profile:-WIDGETS_PROFILE_UUID}"

if ((dry_run)); then
  echo
  echo "Would sign the archive manually with the VIKUNJA_APP_IOS_* certificate in a keychain of its own and export" \
    "it with these options (teamID and profiles from the VIKUNJA_APP_IOS_* profiles):"
  cat "$export_options"
  echo "and upload the IPA with xcrun altool --upload-package and the VIKUNJA_APP_ASC_* key."
  echo "Before the export and again before the upload, it would check with git ls-remote that the tag ${tag} in" \
    "${OFFICIAL_REPOSITORY} on GitHub still points at ${head_commit}."
  reasons="$(printf '%s; ' ${not_releasable[@]+"${not_releasable[@]}"} --dry-run)"
  echo "DRY RUN: NOT PUBLISHED (${reasons%; })"
  exit 0
fi

# A keychain of its own for the export only, first in the search list, its
# private key not exportable and open to codesign alone. security takes
# passwords only as arguments, which other processes of the user can read: in
# this job only Apple's tools and this repository's scripts run.
install_signing() {
  local password p12="${work}/certificate.p12" identity sha1 name certificate listing line profiles_dir pair installed
  password="$(python3 -I -c 'import secrets; print(secrets.token_hex(32))')"
  keychain="${work}/signing.keychain-db"
  security create-keychain -p "$password" "$keychain"
  security set-keychain-settings -lut 21600 "$keychain"
  security unlock-keychain -p "$password" "$keychain"
  if ! printf '%s' "$certificate_base64" | python3 -I tool/ci/ios_signing.py decode "$p12"; then
    fail "VIKUNJA_APP_IOS_CERTIFICATE_BASE64 is not base64"
  fi
  if ! security import "$p12" -k "$keychain" -f pkcs12 -x -T /usr/bin/codesign \
    -P "$certificate_password" >/dev/null; then
    fail "VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD does not open VIKUNJA_APP_IOS_CERTIFICATE_BASE64, a .p12 with the" \
      "certificate and its private key"
  fi
  rm -f "$p12"
  unset certificate_base64 certificate_password
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
  unset password

  identity="$(security find-identity -v -p codesigning "$keychain" |
    sed -n -E 's/^ *[0-9]+\) ([0-9A-F]{40}) "(.*)"$/\1 \2/p' | sort -u)"
  if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
    fail "VIKUNJA_APP_IOS_CERTIFICATE_BASE64 holds $(grep -c . <<<"$identity") valid code signing identities, not" \
      "one (security find-identity -v -p codesigning; trusting the certificate needs Apple's WWDR intermediate" \
      "certificate in the system keychain)"
  fi
  sha1="${identity%% *}"
  name="${identity#* }"
  if [[ "$name" != "Apple Distribution: "*" (${team})" ]]; then
    fail "VIKUNJA_APP_IOS_CERTIFICATE_BASE64 holds \"${name}\", not an Apple Distribution certificate of the" \
      "profiles' team ${team}"
  fi
  certificate="$(security find-certificate -a -p "$keychain" | python3 -I tool/ci/ios_signing.py certificate "$sha1")"
  if [[ "$certificate" != "$committed_certificate" ]]; then
    fail "VIKUNJA_APP_IOS_CERTIFICATE_BASE64's certificate is ${certificate}, ${certificates_file} has" \
      "ios=${committed_certificate}"
  fi

  listing="$(security list-keychains -d user)"
  search_list=()
  while IFS= read -r line; do
    line="$(sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//' <<<"$line")"
    if [[ -n "$line" ]]; then
      search_list+=("$line")
    fi
  done <<<"$listing"
  search_list_changed=1
  security list-keychains -d user -s "$keychain" ${search_list[@]+"${search_list[@]}"}

  # Where Xcode 16 and later look for profiles.
  profiles_dir="${HOME}/Library/Developer/Xcode/UserData/Provisioning Profiles"
  mkdir -p "$profiles_dir"
  for pair in "app:${app_profile}" "widgets:${widgets_profile}"; do
    installed="${profiles_dir}/${pair#*:}.mobileprovision"
    if [[ ! -e "$installed" ]]; then
      installed_profiles+=("$installed")
      cp "${work}/${pair%%:*}.mobileprovision" "$installed"
    fi
  done
  echo "Signing with \"${name}\", certificate SHA-256 ${certificate}, and the profiles ${app_profile} and" \
    "${widgets_profile}."
}

check_remote_tag "$tag" "$head_commit" "$work"
install_signing
export_dir="${work}/export"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" -exportOptionsPlist "$export_options"
remove_signing

ipa="$(ios_exported_ipa "$export_dir")"
echo "IPA: $(sha256_of "$ipa")  $(basename "$ipa")"
check_ios_ipa_signed "$ipa" "$team" "$work" "$committed_certificate"
check_remote_tag "$tag" "$head_commit" "$work"

key_file="${work}/AuthKey.p8"
(set -o noclobber && umask 077 && printf '%s\n' "$key_p8" >"$key_file")
unset key_p8
xcrun altool --upload-package "$ipa" --api-key "$asc_key_id" --api-issuer "$asc_issuer_id" --p8-file-path "$key_file"
echo "Uploaded ${build_name} (${build_number}) to App Store Connect; it appears in TestFlight once processed."
