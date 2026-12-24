#!/usr/bin/env bash
# Captures Google Play screenshots from the real app on an Android emulator.
#
# The Android counterpart of capture_app_store_screenshots.sh: drives the same
# walkthrough (integration_test/store_assets/app_store_screenshots_test.dart)
# and takes a native screenshot each time the test reports a screen as ready.
# Output:
#   store/google-play/captures/phone/   native emulator size
#   store/google-play/captures/tablet/  1600x2560 at 800dp wide
#
# These are raw captures; generate_play_store_marketing.py turns them into the
# captioned pictures Google Play accepts (it limits the aspect ratio to 2:1).
#
# Boot an emulator first. The app is reinstalled, so use one whose DocScanly
# data can be lost (`emulator -avd <name> -read-only` keeps the AVD untouched).
#
# Usage: tool/store_assets/capture_play_store_screenshots.sh [phone|tablet]...
set -euo pipefail

cd "$(dirname "$0")/../.."
ROOT="$PWD"
PACKAGE="com.bruxkey.docscanly"
TEST="integration_test/store_assets/app_store_screenshots_test.dart"
OUT="$ROOT/store/google-play/captures"
SERIAL="${ANDROID_SERIAL:-$(adb devices | awk '/^emulator-.*device$/ {print $1; exit}')}"
[[ -n "$SERIAL" ]] || { echo "No running emulator" >&2; exit 1; }

# stdin is closed: adb would otherwise swallow the log being read below.
device() { adb -s "$SERIAL" "$@" </dev/null; }

demo() { device shell am broadcast -a com.android.systemui.demo -e command "$@" >/dev/null; }

restore() {
  demo exit || true
  device shell wm size reset || true
  device shell wm density reset || true
}
trap restore EXIT

capture() {
  local label="$1" dir="$OUT/$1" log
  mkdir -p "$dir"
  rm -f "$dir"/*.png
  device shell wm size reset
  device shell wm density reset
  if [[ "$label" == tablet ]]; then
    device shell wm size 1600x2560
    device shell wm density 320
  fi
  device shell settings put global sysui_demo_allowed 1
  demo enter
  demo clock -e hhmm 0941
  demo battery -e level 100 -e plugged false
  demo network -e wifi show -e level 4 -e fully true
  demo notifications -e visible false

  # An explicit template: GNU mktemp refuses "-t name" without the X's, and
  # under "set -e" that ended the script before anything was captured.
  log="$(mktemp "${TMPDIR:-/tmp}/play_screens.XXXXXX")"
  flutter test "$TEST" -d "$SERIAL" --dart-define=STORE_SCREENSHOTS=true 2>&1 |
    tee "$log" |
    while IFS= read -r line; do
      echo "$line"
      if [[ "$line" =~ STORE_SCREENSHOT_READY:([A-Za-z0-9_-]+) ]]; then
        shot="${BASH_REMATCH[1]}"
        device exec-out screencap -p >"$dir/$shot.png"
        echo "    captured $label/$shot.png"
        # Directory.systemTemp is the app's code_cache or cache directory,
        # depending on the engine version, so signal in both.
        device shell run-as "$PACKAGE" touch "code_cache/$shot.done" "cache/$shot.done"
      fi
    done
  grep -q "All tests passed" "$log" || { echo "Test run failed for $label; see $log" >&2; return 1; }
}

targets=("$@")
[[ ${#targets[@]} -gt 0 ]] || targets=(phone tablet)
for target in "${targets[@]}"; do
  case "$target" in
    phone | tablet) capture "$target" ;;
    *) echo "Unknown target: $target" >&2; exit 2 ;;
  esac
done
echo "Screenshots written to $OUT"
