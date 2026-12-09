#!/usr/bin/env bash
# Runs the integration tests on the emulator. On a failure or a hang,
# prints what Android logged, so a crash in the service shows up in CI.
cd "$(dirname "$0")/../example"
adb logcat -c
status=0
for t in integration_test/plugin_integration_test.dart integration_test/android_fixes_test.dart; do
  timeout 600 flutter test "$t" -d emulator-5554 || status=1
done
if [ $status -ne 0 ]; then
  echo "::group::logcat"
  adb logcat -d -v time | grep -E "AndroidRuntime|FATAL|ForegroundService|ForegroundTask|flutter|STEP|ActivityManager.*(fgs|Foreground|crash|Killing|died)" | tail -400
  echo "::endgroup::"
fi
exit $status
