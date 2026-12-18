#!/usr/bin/env bash
# The CI job `ios` (on GitHub's macOS runner): an unsigned release build
# for iOS devices, with the licence page's notices and the required-reason
# APIs checked, then the XCTests of the native code on a simulator.
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

part="${1:-all}"
case "$part" in
  cache-key)
    unset DEVELOPER_DIR
    xcodebuild -version | awk '/^Build version / { print "build=" $3 }' >>"$GITHUB_OUTPUT"
    exit 0
    ;;
  all | build | test) ;;
  *) exit 2 ;;
esac

use_selected_xcode
setup_flutter
if on_ci_runner; then
  # Apply the same settings to Flutter's xcodebuild and RunnerTests.
  export XCODE_XCCONFIG_FILE="${RUNNER_TEMP}/compiler-cache.xcconfig"
  cat >"$XCODE_XCCONFIG_FILE" <<EOF
COMPILATION_CACHE_ENABLE_CACHING = YES
COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS = YES
COMPILATION_CACHE_CAS_PATH = ${repo_root}/.cache/xcode
EOF
fi
if [[ "$part" == test ]]; then
  # Hostless RunnerTests only needs the generated Swift package.
  (cd "${repo_root}/app" && flutter build ios --release --no-codesign --config-only --no-pub)
else
  (cd "${repo_root}/app" && flutter build ios --release --no-codesign --no-pub)
  python3 -I "${repo_root}/tool/ci/ios_notices.py" "${repo_root}/app/build/ios/iphoneos/Runner.app"
  python3 -I "${repo_root}/tool/ci/required_reason_apis.py" "${repo_root}/app/build/ios/iphoneos/Runner.app"
fi

if [[ "$part" != build ]]; then
  sdk="$(xcrun --sdk iphonesimulator --show-sdk-version)"
  simulator="$(xcrun simctl list devices available --json | python3 -I "${repo_root}/tool/ci/ios_simulator.py" "$sdk")"
  xcodebuild test -project "${repo_root}/app/ios/Runner.xcodeproj" -scheme RunnerTests \
    -clonedSourcePackagesDirPath "${repo_root}/app/build/ios/SourcePackages" \
    -destination "id=${simulator}" CODE_SIGNING_ALLOWED=NO
fi
