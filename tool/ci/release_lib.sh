# shellcheck shell=bash
# Shared by the release scripts: release.sh, release_build.sh, release_sign.sh,
# release_publish.sh, ios_release.sh, ios_publish.sh and play_listing.sh source
# it after lib.sh, the weekly website_pages.sh alone (decision log: Releases).
# shellcheck disable=SC2034

OFFICIAL_REPOSITORY=go-vikunja/app
# The numeric id as well: another repository renamed to this name does not pass.
OFFICIAL_REPOSITORY_ID=1468952826
# release_publish.sh finds it in the build's NOT_RELEASABLE by this text.
NOT_OFFICIAL_REASON="not a tag run of ${OFFICIAL_REPOSITORY} on GitHub Actions"

release_root="${VIKUNJA_APP_RELEASE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/build/release}"
release_unsigned_dir="${release_root}/unsigned"
release_signed_dir="${release_root}/signed"
release_ios_dir="${release_root}/ios"

# The per-ABI APKs beside the universal one, by Flutter's ABI names. They
# keep the universal APK's version code, so a device moves between them.
RELEASE_APK_ABIS=(arm64-v8a armeabi-v7a x86_64)

# abi: its part of a release.env key, ARM64_V8A for arm64-v8a.
release_abi_key() {
  printf '%s' "$1" | LC_ALL=C tr 'a-z-' 'A-Z_'
}

# apk, its `aapt2 dump badging`, build name, build number, ABI ...: exits
# unless the APK has this version and native code for exactly these ABIs.
check_apk_badging() {
  local apk="$1" badging="$2" name="$3" number="$4" package_line found expected
  shift 4
  package_line="$(sed -n 1p <<<"$badging")"
  if [[ "$package_line" != *" versionCode='${number}' versionName='${name}' "* ]]; then
    echo "error: the version of $(basename "$apk") is not ${name} (${number}): ${package_line}" >&2
    exit 1
  fi
  found="$(sed -n "s/^native-code: //p" <<<"$badging" | tr -d "'" | tr ' ' '\n' | sed '/^$/d' | LC_ALL=C sort |
    tr '\n' ' ')"
  expected="$(printf '%s\n' "$@" | LC_ALL=C sort | tr '\n' ' ')"
  if [[ "$found" != "$expected" ]]; then
    echo "error: $(basename "$apk") has native code for ${found% }, not for ${expected% }" >&2
    exit 1
  fi
}

# tag: German must have every English text (decision log: Languages). A patch
# release (x.y.z with z > 0) may go without when
# VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN names its tag, so the override never
# carries over to the next release; the log then says how many texts
# English stands in for.
# Refusals go to the caller's refuse MESSAGE REASON. Run from the repository.
check_german() {
  local tag="$1" allowed="${VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN:-}" report status=0 translated total
  local missing lacks patch='^v[0-9]+\.[0-9]+\.[1-9][0-9]*(-beta\.[0-9]+)?$'
  report="$(python3 -I tool/l10n_progress.py --min 100 de)" || status=$?
  if ((status == 0)); then
    if [[ -n "$allowed" ]]; then
      echo "German is complete: VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN (${allowed}) is not needed; unset it."
    fi
    return 0
  fi
  if ((status != 1)); then
    refuse "tool/l10n_progress.py could not count the German texts (exit ${status})" "German incomplete"
    return 0
  fi
  read -r _ translated _ total _ <<<"$report"
  missing=$((total - translated))
  lacks="German lacks ${missing} of the ${total} English texts"
  if [[ -z "$allowed" && "$tag" =~ $patch ]]; then
    refuse "${lacks}: a release needs every English text in German (decision log: Languages); finish it on Crowdin and merge Crowdin's pull request, or for this patch release set VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN=${tag} (docs/releasing.md)" \
      "German incomplete"
  elif [[ -z "$allowed" ]]; then
    refuse "${lacks}: a release needs every English text in German (decision log: Languages), and ${tag} is no patch release, so the translations must be complete; finish them on Crowdin and merge Crowdin's pull request" \
      "German incomplete"
  elif [[ "$allowed" != "$tag" ]]; then
    refuse "${lacks}, and VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN names ${allowed}, not ${tag}" "German incomplete"
  elif [[ ! "$tag" =~ $patch ]]; then
    refuse "${lacks}, and VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN is for patch releases only: ${tag} needs German complete" \
      "German incomplete"
  else
    echo "warning: ${lacks}; VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN releases the patch release ${tag} without them," \
      "and English stands in for them (decision log: Languages)" >&2
    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
      echo "::warning title=German incomplete::${tag} is released with ${missing} of ${total} English texts not in German (VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN)"
    fi
  fi
}

# VIKUNJA_APP_SENTRY_DSN, the opt-in crash reports' DSN: unset or empty, the
# build has no crash reports; otherwise it must be
# https://<key>@<host>/<project id> on sentry.io or a subdomain of it, since
# the network security config takes https and the system CAs only for those
# hosts (decision log: Diagnostics). Exits on any other value. It never prints
# the value, not even in part; GitHub's log still shows it with the step's
# env, unmasked as a variable, and every build carries it.
check_sentry_dsn() {
  local LC_ALL=C dsn="${VIKUNJA_APP_SENTRY_DSN:-}"
  local rule='^https://[A-Za-z0-9]+@([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)*sentry\.io/[0-9]+$'
  if [[ -z "$dsn" ]]; then
    echo "notice: VIKUNJA_APP_SENTRY_DSN is not set, so this build has no crash reports (decision log: Diagnostics)"
  elif [[ "$dsn" =~ $rule ]]; then
    echo "OK: VIKUNJA_APP_SENTRY_DSN is an https DSN on sentry.io (decision log: Diagnostics)."
  else
    echo "error: VIKUNJA_APP_SENTRY_DSN must be https://<key>@<host>/<project id>, the host sentry.io or a" \
      "subdomain of it, without a port, a password, spaces, line breaks or anything after the id (decision log: Diagnostics); its value" \
      "is not shown" >&2
    exit 1
  fi
}

# The only runs that publish: GitHub Actions on a tag of the official repository.
official_release_run() {
  [[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REPOSITORY:-}" == "$OFFICIAL_REPOSITORY" &&
    "${GITHUB_REPOSITORY_ID:-}" == "$OFFICIAL_REPOSITORY_ID" && "${GITHUB_REF_TYPE:-}" == tag ]]
}

# file key: the value of the file's first KEY= line, empty without one.
release_env_value() {
  if [[ ! -f "$1" ]]; then
    echo "error: $1 is missing" >&2
    return 1
  fi
  sed -n "s/^$2=//p" "$1" | sed -n 1p
}

# tag, commit, work folder: exits unless the tag in GITHUB_REPOSITORY on
# GitHub still points at the commit this run built. The tag may have been
# moved since the build (a tag ruleset, if set, forbids it), and the checkout's
# own tag is always the built commit, so only GitHub can tell.
check_remote_tag() {
  local listing tagged
  if ! listing="$(GIT_TERMINAL_PROMPT=0 git ls-remote "https://github.com/${GITHUB_REPOSITORY}" \
    "refs/tags/$1" "refs/tags/$1^{}" 2>"$3/git.err")"; then
    echo "error: git ls-remote failed:" >&2
    sed 's/^/  /' "$3/git.err" >&2
    exit 1
  fi
  tagged="$(awk -v ref="refs/tags/$1" '$2 == (ref "^{}") { peeled = $1 } $2 == ref { direct = $1 }
    END { print (peeled != "" ? peeled : direct) }' <<<"$listing")"
  if [[ "$tagged" != "$2" ]]; then
    echo "error: the tag $1 points at ${tagged:-nothing} in ${GITHUB_REPOSITORY}, not at $2, the commit this" \
      "run built: nothing more is published from this run" >&2
    exit 1
  fi
  echo "The tag $1 still points at the built commit $2."
}

# GitHub masks a multi-line secret line by line, not the values inside it.
github_mask() {
  local value="$1"
  if [[ "${GITHUB_ACTIONS:-}" != true || -z "$value" ]]; then
    return 0
  fi
  value=${value//\%/%25}
  value=${value//$'\r'/%0D}
  value=${value//$'\n'/%0A}
  printf '::add-mask::%s\n' "$value"
}

# RUNNER_TEMP is emptied after every GitHub job.
release_work_dir() {
  mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/vikunja-app-release.XXXXXX"
}

# jdk_tool keytool|jarsigner: JAVA_HOME's copy, which ci_gradle_setup may
# have switched, else the one on PATH.
jdk_tool() {
  if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/$1" ]]; then
    echo "${JAVA_HOME}/bin/$1"
  else
    echo "$1"
  fi
}

# The vikunja.io pages that the app's About page (WebsitePage in
# app/lib/app/legal.dart) and the store listings (fastlane/metadata/, Play's
# account deletion URL in docs/store-listing.md) link, which the stores need
# live; test_website_pages.py keeps them equal. Links into Vikunja's docs are
# not release blockers.
RELEASE_WEBSITE_PAGES=(
  https://vikunja.io/help/mobile
  https://vikunja.io/help/mobile#delete-your-account
  https://vikunja.io/privacy/
  https://vikunja.io/privacy/#mobile-app
  https://vikunja.io/imprint/
)

# The release's check: fetch_website_pages, which
# VIKUNJA_APP_SKIP_WEBSITE_CHECK=true skips, so that a hotfix does not wait for
# the website; false or unset runs it, and any other value is refused.
# Usage: check_website_pages [--would]
check_website_pages() {
  local skip="${VIKUNJA_APP_SKIP_WEBSITE_CHECK:-false}"
  case "$skip" in
    true)
      if [[ "${1:-}" == --would ]]; then
        echo "Would skip the check of the website pages: VIKUNJA_APP_SKIP_WEBSITE_CHECK is true."
      else
        echo "warning: the website pages are not checked: VIKUNJA_APP_SKIP_WEBSITE_CHECK is true; open them yourself" >&2
        if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
          echo "::warning title=Website pages not checked::This release goes out without the check of the pages on vikunja.io (VIKUNJA_APP_SKIP_WEBSITE_CHECK is true); set it to false again after the release."
        fi
      fi
      return 0
      ;;
    false) ;;
    *)
      refuse "VIKUNJA_APP_SKIP_WEBSITE_CHECK is ${skip}: it must be true or false" "VIKUNJA_APP_SKIP_WEBSITE_CHECK"
      ;;
  esac
  fetch_website_pages "$@"
}

# Each page must answer 200 signed out, after at most five redirects over
# https. Failures go to the caller's refuse MESSAGE REASON after the loop, since
# refuse may exit; --would only names the checks. An anchor is not checked, so
# a page is fetched once. The weekly website_pages.sh calls it without the
# release's switch.
# Usage: fetch_website_pages [--would]
fetch_website_pages() {
  local url page seen=" " status failed_messages=() failed_reasons=() i
  for url in "${RELEASE_WEBSITE_PAGES[@]}"; do
    page="${url%%#*}"
    if [[ "$seen" == *" ${page} "* ]]; then
      continue
    fi
    seen+="${page} "
    if [[ "${1:-}" == --would ]]; then
      echo "Would check that ${page} opens signed out."
      continue
    fi
    status="$(curl --silent --location --max-redirs 5 --proto =https --max-time 30 --retry 3 \
      --output /dev/null --write-out '%{http_code}' "$page" || true)"
    if [[ "$status" == 200 ]]; then
      echo "OK: ${page} opens signed out."
    else
      failed_messages+=("${page} answered ${status:-nothing}: the app or a store listing links it, so it must open for everyone signed out (docs/vikunja-io-drafts.md)")
      failed_reasons+=("${page} answered ${status:-nothing}")
    fi
  done
  for ((i = 0; i < ${#failed_reasons[@]}; i++)); do
    refuse "${failed_messages[i]}" "${failed_reasons[i]}"
  done
}

# Each signed bundle of the iOS app: its path in the app's folder, its bundle
# id and its committed entitlements.
IOS_SIGNED_BUNDLES=(
  "Runner.app io.vikunja.app app/ios/Runner/Runner.entitlements"
  "Runner.app/PlugIns/VikunjaWidgets.appex io.vikunja.app.widgets app/ios/VikunjaWidgets/VikunjaWidgets.entitlements"
)

# file, team id[, the App Store profiles' UUIDs of io.vikunja.app and
# io.vikunja.app.widgets]: the export options of the App Store IPA, signed
# manually with the profiles or else automatically for the team.
# manageAppVersionAndBuildNumber off: the version is the tag's, never Xcode's.
write_ios_export_options() {
  local signing="	<key>signingStyle</key>
	<string>automatic</string>"
  if (($# == 4)); then
    signing="	<key>provisioningProfiles</key>
	<dict>
		<key>io.vikunja.app</key>
		<string>$3</string>
		<key>io.vikunja.app.widgets</key>
		<string>$4</string>
	</dict>
	<key>signingCertificate</key>
	<string>Apple Distribution</string>
	<key>signingStyle</key>
	<string>manual</string>"
  fi
  cat >"$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>export</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>method</key>
	<string>app-store-connect</string>
${signing}
	<key>teamID</key>
	<string>$2</string>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
PLIST
  plutil -lint "$1" >/dev/null
}

# The folder of an export: prints its one IPA, or fails.
ios_exported_ipa() {
  local ipas
  shopt -s nullglob
  ipas=("$1"/*.ipa)
  shopt -u nullglob
  if ((${#ipas[@]} != 1)); then
    echo "error: no single IPA in $1: the export failed (see above)" >&2
    return 1
  fi
  echo "${ipas[0]}"
}

# the archive's Products/Applications, work folder: exits unless each
# bundle's ad hoc signature from ios_release.sh --archive carries exactly its
# committed entitlements, which the export takes over. Compared as parsed
# property lists, as codesign sorts the keys.
check_ios_archived_entitlements() {
  local line path entitlements signed="$2/archived-entitlements.plist"
  for line in "${IOS_SIGNED_BUNDLES[@]}"; do
    read -r path _ entitlements <<<"$line"
    path="$1/${path}"
    if ! codesign -d --entitlements - --xml "$path" >"$signed" 2>/dev/null ||
      ! python3 -I tool/ci/ios_signing.py adhoc "$signed" "$entitlements"; then
      echo "error: $(basename "$path") in the archive is not signed with exactly the entitlements of" \
        "${entitlements}" >&2
      exit 1
    fi
  done
}

# ipa, team id, work folder[, the certificate's SHA-256]: exits unless each of
# the IPA's bundles has a valid signature by an Apple Distribution certificate
# of the team, by the certificate of that SHA-256 when it is given, with its
# committed entitlements and only those an App Store export adds. The export
# signs each bundle again, and the App Group must survive it.
check_ios_ipa_signed() {
  local line path bundle_id entitlements deep certificate unpacked="$3/ipa" signed="$3/signed.plist"
  local details="$3/signature.txt" leaf="$3/leaf-certificate-"
  rm -rf "$unpacked"
  ditto -x -k "$1" "$unpacked"
  for line in "${IOS_SIGNED_BUNDLES[@]}"; do
    read -r path bundle_id entitlements <<<"$line"
    deep=()
    if [[ "$path" == *.app ]]; then
      deep=(--deep)
    fi
    path="${unpacked}/Payload/${path}"
    if ! codesign --verify --strict ${deep[@]+"${deep[@]}"} "$path" 2>"$details"; then
      echo "error: $(basename "$path") in the IPA has no valid signature:" >&2
      sed 's/^/  /' "$details" >&2
      exit 1
    fi
    if ! codesign -d --entitlements - --xml "$path" >"$signed" 2>/dev/null; then
      echo "error: $(basename "$path") in the IPA carries no signed entitlements" >&2
      exit 1
    fi
    python3 -I tool/ci/ios_signing.py entitlements "$signed" "$2" "$bundle_id" "$entitlements"
    codesign -d -vv "$path" 2>"$details" || true
    certificate=()
    if [[ -n "${4:-}" ]]; then
      rm -f "$leaf"*
      codesign -d --extract-certificates="$leaf" "$path" 2>/dev/null || true
      certificate=("${leaf}0" "$4")
    fi
    python3 -I tool/ci/ios_signing.py signature "$details" "$2" "$bundle_id" ${certificate[@]+"${certificate[@]}"}
  done
  echo "Verified: the IPA's Runner.app and VikunjaWidgets.appex have valid signatures by an Apple Distribution" \
    "certificate of the team $2${4:+, the certificate $4,} with their committed entitlements and only those the" \
    "export adds."
}
