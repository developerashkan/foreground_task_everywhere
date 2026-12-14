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
  flutter test "$t" -d emulator-5554 --dart-define=ANDROID_API=$API &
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
    return 2
  fi
  wait $job
}

# A run that hangs is retried once: the hang seen on the API 34 emulator
# froze the test's main isolate while the app and the service kept running,
# and never happened with the Dart Development Service off.
for t in $FILES; do
  run_file "$t"; r=$?
  if [ $r -eq 79 ]; then
    # flutter test sometimes loses a passed result ("No tests were found").
    echo "::warning::$t: the result was lost; running it again"
    run_file "$t" || status=1
  elif [ $r -eq 2 ]; then
    echo "::warning::$t hung on the emulator; running it again"
    run_file "$t" || status=1
  elif [ $r -ne 0 ]; then
    status=1
  fi
done
exit $status
