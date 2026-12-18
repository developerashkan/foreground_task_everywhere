#!/usr/bin/env bash
# Runs the integration tests on the emulator. On a failure or a hang,
# prints what Android logged and, for a hang, every thread's stack.
cd "$(dirname "$0")/../example"
PKG=io.github.developerashkan.foreground_task_everywhere_example
adb root >/dev/null 2>&1; sleep 2
API=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
FILES="integration_test/plugin_integration_test.dart integration_test/android_fixes_test.dart integration_test/android_phase2_test.dart integration_test/android_phase4_test.dart integration_test/android_phase5_test.dart"
if [ "$API" -ge 35 ]; then
  # Android 15 time limits: give dataSync 15 s instead of 6 h.
  adb shell device_config set_sync_disabled_for_tests persistent
  adb shell device_config put activity_manager data_sync_fgs_timeout_duration 15000
  FILES="$FILES integration_test/android15_timeout_test.dart integration_test/android15_switch_test.dart"
fi
status=0
run_file() {
  t=$1
  adb logcat -c
  flutter test "$t" -d emulator-5554 --dart-define=ANDROID_API=$API > run.log 2>&1 &
  job=$!
  for i in $(seq 1 360); do kill -0 $job 2>/dev/null || break; sleep 1; done
  if kill -0 $job 2>/dev/null; then
    echo "$t hung"
    pid=$(adb shell pidof $PKG | tr -d '\r')
    echo "::group::dart isolates"
    for uri in $(adb logcat -d -v raw --pid="$pid" | grep -o 'http://127.0.0.1:[0-9]*/[^ ]*/' | sort -u); do
      port=$(echo "$uri" | sed -E 's#http://127.0.0.1:([0-9]+)/.*##')
      adb forward tcp:$port tcp:$port >/dev/null
      python3 - "$uri" <<'PY'
import json, sys, urllib.request
base = sys.argv[1]
def get(m, **q):
    qs = "&".join(f"{k}={v}" for k, v in q.items())
    return json.load(urllib.request.urlopen(f"{base}{m}?{qs}", timeout=10))["result"]
for ref in get("getVM")["isolates"]:
    iso = get("getIsolate", isolateId=ref["id"])
    pe = iso.get("pauseEvent", {})
    print("ISOLATE", ref["name"], "pause:", pe.get("kind"), (pe.get("exception") or {}).get("valueAsString", ""))
    try:
        for f in get("getStack", isolateId=ref["id"]).get("frames", [])[:25]:
            c = f.get("code", {}); loc = f.get("location", {})
            print("   ", c.get("name"), (loc.get("script") or {}).get("uri", ""), loc.get("line", ""))
    except Exception as e:
        print("    stack:", e)
PY
    done
    echo "::endgroup::"
    echo "::group::thread stacks of $pid"
    adb shell kill -3 "$pid"; sleep 5
    adb shell 'ls -t /data/anr/ | head -1' | tr -d '\r' | xargs -I{} adb shell cat /data/anr/{} | sed -n '1,400p'
    echo "::endgroup::"
    echo "::group::app log"
    adb logcat -d -v time --pid="$pid" | grep -v "Choreographer\|EGL_emulation" | tail -300
    echo "::endgroup::"
    kill $job; adb shell am force-stop $PKG
    cat run.log
    return 2
  fi
  wait $job; r=$?
  cat run.log
  return $r
}

# The tool lost the result ("No tests were found", exit 79) although the
# test itself reported a pass and no failure.
passed_but_lost() {
  grep -q "No tests were found" run.log && grep -q "✅" run.log && ! grep -q "❌" run.log
}

# A run that hangs is retried once: the hang seen on the API 34 emulator
# froze the test's main isolate while the app and the service kept running,
# and never happened with the Dart Development Service off.
for t in $FILES; do
  run_file "$t"; r=$?
  if [ $r -eq 79 ]; then
    # flutter test sometimes loses a passed result ("No tests were found").
    echo "::warning::$t: the result was lost; running it again"
    run_file "$t"; r=$?
    if [ $r -eq 79 ] && passed_but_lost; then
      echo "::warning::$t: the result was lost again, but the test reported a pass"
    elif [ $r -ne 0 ]; then
      status=1
    fi
  elif [ $r -eq 2 ]; then
    echo "::warning::$t hung on the emulator; running it again"
    run_file "$t" || status=1
  elif grep -q "Failed to start Dart Development Service" run.log; then
    # The tool could not start; no test ran.
    echo "::warning::$t: the Dart Development Service did not start; running it again"
    run_file "$t" || status=1
  elif [ $r -ne 0 ]; then
    status=1
  fi
done
# The kill test: phase a leaves a task working, this kills the process with
# kill -9 (no onDestroy, like the OS or a battery manager), phase b checks the
# next launch sees "killed" and can resume.
kill_test() {
  t=integration_test/android_kill_test.dart
  adb logcat -c
  flutter test "$t" -d emulator-5554 --no-uninstall --reporter expanded --dart-define=ANDROID_API=$API --dart-define=KILL_PHASE=a > kill_a.log 2>&1 &
  job=$!
  ready=0
  for i in $(seq 1 360); do
    # print() of an integration test goes to the flutter tool's output (live
    # with the expanded reporter), not always to logcat: look at both.
    if grep -q FTE_KILL_ME kill_a.log || adb logcat -d | grep -q FTE_KILL_ME; then ready=1; break; fi
    kill -0 $job 2>/dev/null || break
    sleep 1
  done
  pid=$(adb shell pidof $PKG | tr -d '\r')
  if [ $ready -ne 1 ] || [ -z "$pid" ]; then
    echo "kill test: the task did not get to work"; cat kill_a.log
    kill $job 2>/dev/null; return 1
  fi
  echo "kill -9 $pid while the task works"
  adb shell kill -9 "$pid"
  for i in $(seq 1 120); do kill -0 $job 2>/dev/null || break; sleep 1; done
  kill $job 2>/dev/null; wait $job 2>/dev/null
  sleep 3
  kill_phase_b && return 0
  if grep -q "Failed to start Dart Development Service" kill_b.log; then
    # The tool did not start and no test ran: the killed run is still there.
    echo "::warning::kill test: the Dart Development Service did not start; running phase b again"
    kill_phase_b
  else
    return 1
  fi
}

kill_phase_b() {
  flutter test integration_test/android_kill_test.dart -d emulator-5554 --no-uninstall --dart-define=ANDROID_API=$API --dart-define=KILL_PHASE=b > kill_b.log 2>&1
  r=$?; cat kill_b.log; return $r
}

# Before trying the kill test again: Android restarts a killed sticky
# service by itself, so stop the app for a clean phase a.
kill_test_reset() {
  adb wait-for-device
  adb shell am force-stop $PKG
  sleep 2
}
kill_test || { echo "::warning::kill test failed; running it again"; kill_test_reset; kill_test || status=1; }

exit $status
