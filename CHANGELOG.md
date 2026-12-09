## 0.2.0-dev.1

* Android and iOS are now part of this package: the Dart API and the native code of `flutter_foreground_task` 11.0.3 (MIT, by Dev-hwang) were brought in, so their open bugs can be fixed here. `flutter_foreground_task` is no longer a dependency.
* The API is unchanged. To move over: change the import, the Android service name and the iOS refresh identifier (see "Moving from flutter_foreground_task" in the README). Data saved with `saveData` is kept.
* `ForegroundTaskDesktop.wasLaunchedAtLogin()` returns `false` on Android and iOS instead of throwing.
* CI runs the integration test on Android emulators (API 29 and 34) and on the iOS simulator as well.

## 0.1.0

* First release: Windows, macOS and Linux implementation of `flutter_foreground_task` 11.x. Re-exports its API, so one dependency covers all five platforms.
* The TaskHandler runs in a Dart isolate with background platform channels.
* Closing the window hides it while the service runs.
* Tray icon (Windows), menu bar item (macOS) and AppIndicator (Linux), with the notification buttons plus Open and Quit.
* Efficiency mode / App Nap prevention, `allowWakeLock` and `autoRunOnBoot` (launch at login).
* The task is restarted if its isolate dies (`allowAutoRestart`).
* Integration test passes in CI on Windows, macOS (arm64 and Intel) and Linux.
