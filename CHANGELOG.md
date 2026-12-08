## 0.1.0

* First release: Windows and macOS implementation of `flutter_foreground_task` 11.x.
* The TaskHandler runs in a Dart isolate with background platform channels.
* Closing the window hides it while the service runs.
* Tray icon (Windows) and menu bar item (macOS), with the notification buttons plus Open and Quit.
* Efficiency mode / App Nap prevention, `allowWakeLock` and `autoRunOnBoot` (launch at login).
* The task is restarted if its isolate dies (`allowAutoRestart`).
* macOS is untested in this release.
