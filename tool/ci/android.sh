#!/usr/bin/env bash
# The CI job `android`: the release APK with the debug key (no key reaches
# this job), its 64-bit native libraries' alignment for 16 KB pages, its
# exported components, the widgets' Kotlin tests and the API-level lint of the
# app's and the in-repo plugins' Kotlin (decision log: Releases).
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

part="${1:-all}"
case "$part" in
  all | build | test) ;;
  *) exit 2 ;;
esac

setup_flutter
ci_gradle_setup parallel
if [[ "$part" == build ]] && on_ci_runner; then
  # Keep task outputs outside the shared Gradle dependency cache.
  echo org.gradle.caching=true >>"$GRADLE_USER_HOME/gradle.properties"
  mkdir -p "$GRADLE_USER_HOME/init.d"
  cat >"$GRADLE_USER_HOME/init.d/apk-cache.gradle" <<'GRADLE'
settingsEvaluated { settings ->
    settings.buildCache.local.directory = new File(gradle.gradleUserHomeDir, 'apk-tasks')
}
GRADLE
fi

if [[ "$part" == test ]]; then
  # Generate the wrapper and local.properties without assembling the APK.
  (cd "${repo_root}/app" && flutter build apk --release --config-only --no-pub)
else
  (cd "${repo_root}/app" && flutter build apk --release --no-pub)
  python3 -I "${repo_root}/tool/ci/elf_alignment.py" \
    "${repo_root}/app/build/app/outputs/flutter-apk/app-release.apk" arm64-v8a x86_64
  python3 -I "${repo_root}/tool/check_exported_components.py" --self-test
  python3 -I "${repo_root}/tool/check_exported_components.py" \
    "${repo_root}/app/build/app/intermediates/merged_manifests/release/processReleaseManifest/AndroidManifest.xml"
fi

if [[ "$part" != build ]]; then
  (cd "${repo_root}/app/android" && ./gradlew :app:testDebugUnitTest -x compileFlutterBuildDebug)
  (cd "${repo_root}/app/android" && ./gradlew -Pvikunja.apiLevelLint=true :app:lintRelease \
    :vikunja_widgets:lintRelease :vikunja_storage_flush:lintRelease :vikunja_action_hold:lintRelease \
    -x compileFlutterBuildRelease)
fi
