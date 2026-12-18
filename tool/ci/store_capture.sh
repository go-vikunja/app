#!/usr/bin/env bash
# Builds only the test entry point. Every target is disposable.
set -euo pipefail
# shellcheck source=tool/ci/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$repo_root"

platform="${1:-}"
case "$platform" in
  ios) use_selected_xcode ;;
  android) ci_gradle_setup ;;
  test) ;;
  *) echo 'usage: tool/ci/store_capture.sh ios|android|test' >&2; exit 2 ;;
esac
setup_flutter
data="$(python3 -I tool/ci/store_data.py)"
driver=test/store_screenshots.dart
if [[ "$platform" == test ]]; then
  cd app
  exec flutter test --no-pub --dart-define="STORE_DATA=$data" "$driver"
fi

export STORE_SCREENSHOT_ROOT="$repo_root/build/screens/$platform"
if [[ -e "$STORE_SCREENSHOT_ROOT" ]]; then
  echo "Remove $STORE_SCREENSHOT_ROOT before taking a fresh set." >&2
  exit 1
fi

mkdir -p "$repo_root/build"
export STORE_PNG="$repo_root/build/store-png"
dart compile exe tool/ci/store_png.dart -o "$STORE_PNG"

capture() {
  local locale
  for locale in en-US de-DE; do
    tool/store_screenshots.sh --automated "$platform" "$device" "$locale" "$1"
  done
}

simulator() (
  local type
  type="$(xcrun simctl list devicetypes -j | python3 -I -c '
import json,sys
print(next(t["identifier"] for t in json.load(sys.stdin)["devicetypes"]
           if t["name"] == sys.argv[1] or t["name"].startswith(sys.argv[1] + " (M")))
' "$1")"
  device="$(xcrun simctl create VikunjaScreens "$type")"
  trap 'xcrun simctl delete "$device"' EXIT
  xcrun simctl bootstatus "$device" -b
  xcrun simctl install "$device" app/build/ios/iphonesimulator/Runner.app
  xcrun simctl launch "$device" io.vikunja.app --disable-vm-service-publication
  capture "$2"
)

emulate() (
  local avd="screens-$1" pid
  echo no | avdmanager create avd --name "$avd" --package "$image"
  cat >>"$ANDROID_AVD_HOME/$avd.avd/config.ini" <<EOF
hw.lcd.width=$2
hw.lcd.height=$3
hw.lcd.density=$4
hw.keyboard=yes
hw.mainKeys=no
hw.ramSize=3072
EOF
  emulator -avd "$avd" -port 5554 -no-window -no-snapshot -no-boot-anim -no-audio -gpu swiftshader &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
  device=emulator-5554
  export ANDROID_SERIAL="$device"
  timeout 240 adb wait-for-device
  until [[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]; do
    kill -0 "$pid"
    sleep 2
  done
  adb shell input keyevent KEYCODE_WAKEUP
  adb shell wm dismiss-keyguard
  adb shell settings put system time_12_24 24
  adb install app/build/app/outputs/flutter-apk/app-debug.apk
  adb shell am start -W -n io.vikunja.app/.MainActivity
  capture "$1"
)

if [[ "$platform" == ios ]]; then
  (cd app && flutter build ios --simulator --debug -t "$driver" --dart-define="STORE_DATA=$data")
  simulator 'iPhone 17 Pro Max' phone
  simulator 'iPhone 17 Pro' phone
  simulator 'iPad Pro 13-inch' tablet
else
  on_ci_runner || { echo "Android capture needs a disposable GitHub runner" >&2; exit 1; }
  export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
  export ANDROID_AVD_HOME="$RUNNER_TEMP/avd"
  mkdir -p "$ANDROID_AVD_HOME"
  sudo setfacl -m "u:$(id -un):rw" /dev/kvm
  image='system-images;android-35;google_apis;x86_64'
  sdkmanager "emulator" "$image"
  (cd app && flutter build apk --debug -t "$driver" --dart-define="STORE_DATA=$data")
  emulate phone 1080 1920 440
  emulate tablet 2560 1440 320
fi
