#!/usr/bin/env bash
# Run on the GitHub runner while android-emulator-runner has ADB connected.
set -Eeuo pipefail

: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
APK="$RUNNER_TEMP/termux.apk"
ANDROID_LOG="$RUNNER_TEMP/android-emulator-logcat.txt"
PACKAGE_LOG="$RUNNER_TEMP/termux-package.txt"
PACKAGE="com.termux"
TERMUX_HOME="/data/data/$PACKAGE/files/home"
TERMUX_PREFIX="/data/data/$PACKAGE/files/usr"
TERMUX_BASH="$TERMUX_PREFIX/bin/bash"

capture_failure() {
    local status=$?
    if (( status != 0 )); then
        echo "Android Termux test failed; capturing diagnostics before emulator teardown." >&2
        adb logcat -d -t 2000 > "$ANDROID_LOG" 2>&1 || true
        adb shell dumpsys package "$PACKAGE" > "$PACKAGE_LOG" 2>&1 || true
    fi
    trap - EXIT
    exit "$status"
}
trap capture_failure EXIT

[[ -s "$APK" ]] || { echo "Termux APK missing: $APK" >&2; exit 1; }

echo "=== Install and launch the real Termux app ==="
adb install "$APK"
adb shell monkey -p "$PACKAGE" 1

echo "=== Wait for Termux first-run bootstrap ==="
ready=false
for _ in $(seq 1 180); do
    if adb shell run-as "$PACKAGE" test -x "$TERMUX_BASH" >/dev/null 2>&1; then
        ready=true
        break
    fi
    sleep 2
done
if [[ "$ready" != true ]]; then
    echo "Termux bootstrap did not create its bash executable within 6 minutes." >&2
    exit 1
fi

echo "=== Copy the integration scripts into Termux private HOME ==="
adb shell run-as "$PACKAGE" /system/bin/sh -c "cat > $TERMUX_HOME/udroid-gpu-host" < gpu/udroid-gpu-host
adb shell run-as "$PACKAGE" /system/bin/sh -c "cat > $TERMUX_HOME/termux-virgl-ci.sh" < .github/scripts/termux-virgl-emulator-smoke.sh

echo "=== Run the Termux-side integration test ==="
adb shell run-as "$PACKAGE" "$TERMUX_BASH" "$TERMUX_HOME/termux-virgl-ci.sh"

echo "=== Save emulator diagnostics ==="
adb logcat -d -t 1000 > "$ANDROID_LOG" 2>&1 || true
adb shell dumpsys package "$PACKAGE" > "$PACKAGE_LOG" 2>&1 || true
echo "ANDROID_TERMUX_VIRGL_TEST=PASS"
