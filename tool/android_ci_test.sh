#!/usr/bin/env bash
# Runs the integration tests on the emulator. On a failure or a hang,
# prints what Android logged and, for a hang, every thread's stack.
cd "$(dirname "$0")/../example"
PKG=io.github.developerashkan.foreground_task_everywhere_example
adb root >/dev/null 2>&1; sleep 2
status=0
for t in integration_test/plugin_integration_test.dart integration_test/android_fixes_test.dart; do
  adb logcat -c
  flutter test "$t" -d emulator-5554 &
  job=$!
  for i in $(seq 1 360); do kill -0 $job 2>/dev/null || break; sleep 1; done
  if kill -0 $job 2>/dev/null; then
    echo "::error::$t hung"
    pid=$(adb shell pidof $PKG | tr -d '\r')
    echo "::group::thread stacks of $pid"
    adb shell kill -3 "$pid"; sleep 5
    adb shell 'ls -t /data/anr/ | head -1' | tr -d '\r' | xargs -I{} adb shell cat /data/anr/{} | sed -n '1,400p'
    echo "::endgroup::"
    echo "::group::app log"
    adb logcat -d -v time --pid="$pid" | grep -v "Choreographer\|EGL_emulation" | tail -300
    echo "::endgroup::"
    kill $job; status=1
  else
    wait $job || status=1
  fi
done
exit $status
