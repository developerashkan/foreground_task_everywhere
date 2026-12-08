## 0.1.0

* First release: Windows, macOS and Linux implementation of `flutter_foreground_task` 11.x. Re-exports its API, so one dependency covers all five platforms.
* The TaskHandler runs in a Dart isolate with background platform channels.
* Closing the window hides it while the service runs.
* Tray icon (Windows), menu bar item (macOS) and AppIndicator (Linux), with the notification buttons plus Open and Quit.
* Efficiency mode / App Nap prevention, `allowWakeLock` and `autoRunOnBoot` (launch at login).
* The task is restarted if its isolate dies (`allowAutoRestart`).
* Integration test passes in CI on Windows, macOS (arm64 and Intel) and Linux.
