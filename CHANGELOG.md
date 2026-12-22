## 0.5.2

* Android: components left in `AndroidManifest.xml` from flutter_foreground_task (`com.pravera.flutter_foreground_task...`) are reported in the log when the service starts (tag `ForegroundTaskManifest`). Their classes do not exist in this package, and Android crashes the app when it starts one (upstream #360). The README's move guide says to remove them.
* Android: `startService` fails at once with a message saying what to declare when this package's `ForegroundService` is missing from the manifest, instead of doing nothing until the start times out.
* README: upstream #342 (`SecurityException` in `startForeground` on Samsung Android 14) has the same cause as #320 and #354, fixed since 0.2.0.
* All Dart files are formatted (pub.dev static analysis), and CI checks it.

## 0.5.1

* Web: the package is now WebAssembly-ready (`flutter build web --wasm`). The public libraries no longer import `dart:isolate` on the web: the UI's data port and the desktop class (`ForegroundTaskDesktop`, a stand-in that does nothing on the web) are picked by conditional imports. Checked with a `--wasm` build running in Chrome.
* `FlutterForegroundTask.receivePort` (`@visibleForTesting`) is now an `Object?`, and `streamSubscription` is gone; they were internals of `initCommunicationPort`.
* Shorter package description.

## 0.5.0

* Web: the task now runs on the web while the page is open, instead of every call throwing. The `TaskHandler` runs in the page; repeat events come from a small Web Worker, so a background tab keeps getting them; a Web Lock keeps Chromium from freezing the tab while the service runs; the notification is a browser notification when the user allowed them (no buttons); closing the tab calls `onDestroy` (not waited for) and is noted as `appTerminated`. Nothing runs after the tab is closed, and `getBackgroundCapabilities()` says so (`BackgroundMode.none`). Tested in Chrome in CI.
* New `FlutterForegroundTask.getLastStop()`: how the last run of the task ended (`ServiceStopReason.stopped`, `timeout`, `appTerminated` or `killed`), when, and when it started. A run that ended without `onDestroy` (killed by the OS, a battery manager or "Force stop", or crashed) is detected on the next start, so work can resume from a checkpoint instead of starting over. The reason is saved before `onDestroy` runs.
* New `FlutterForegroundTask.getBackgroundCapabilities()`: whether background work is continuous (Android, desktop), periodic (iOS background refresh) or only while the app is open, whether iOS 26 continued processing is there, and what can stop it on this device (`BackgroundLimit.batteryOptimized`, `manufacturerMayStop`, `backgroundRefreshOff`).
* `onDestroy` now learns from Android and iOS why the service stops (the native side sends a map; a plain bool is still understood).
* README: "When the task is killed: checkpoint and resume", and what a force-quit does on each platform. Fixed the claim that iOS background refresh restarts the task after a force-quit (it does not).
* CI: an Android test kills the app with `kill -9` while the task works and checks the next launch resumes.

## 0.4.0

* Desktop: new `DesktopTaskOptions.showSystemNotification`: a real system notification (Windows notification, macOS Notification Center, Linux libnotify) when the service starts and when its title or text changes. Clicking it is `onNotificationPressed`; on macOS and Linux it carries the notification buttons.
* Desktop: `notificationProgress` is shown on the taskbar button (Windows) or the Dock icon (macOS), and as a percentage in the tray / menu bar tooltip and menu (all three).
* Android 16: `notificationProgress` uses the progress-centric `Notification.ProgressStyle`. The plugin compiles against SDK 36.
* Android: `launchApp()` returns `Future<bool>`. When Android 10+ does not let the app open itself from the background, a "tap to open" notification is shown instead of nothing (#301).
* Android 17: tested in CI on an Android 17 emulator with the app targeting API 37. `launchApp()` uses `MODE_BACKGROUND_ACTIVITY_START_ALLOW_IF_VISIBLE` on Android 16+, as Android 17 asks.
* Android: `wakeUpScreen()` holds its wake lock for 3 s instead of releasing it at once (#317).
* `sendDataToMain` returns whether anything listens (idea of upstream PR #403).
* Windows: the tray tooltip showed a literal `\n` between the title and the text; it is a line break now.
* README: #398, #393 and #349 listed as fixed (the iOS refresh registration and continued processing of 0.3.0).

## 0.3.0

iOS and notification fixes of `flutter_foreground_task` 11.0.3.

* Android: notification buttons reach `onNotificationButtonPressed` reliably. The presses go to a receiver declared in the manifest, named explicitly, instead of an implicit broadcast to a receiver the service registered at run time, and each button's PendingIntent always carries its current id (#322, #313).
* Android: `playSound: true` works. The channel is created with at least `IMPORTANCE_DEFAULT` (the default `LOW` never makes a sound); a warning is logged when an existing channel cannot be changed (#329).
* New `NotificationProgress` for `startService` / `updateService(notificationProgress: ...)`: a progress bar in the Android notification, indeterminate or none (idea of upstream PR #394).
* New `setAndroidNotificationVisible` / `isAndroidNotificationVisible`: hide the notification while the service runs (it becomes a background service tied to the app's life) and show it again (#306).

* Background app refresh runs the task's `onRepeatEvent` once instead of only waiting 25 seconds, and starts the task again (`TaskStarter.system`) if iOS had ended the app while the service ran (#374).
* When the app is ended, `onDestroy` gets up to 3 s with the main thread working, so its async work finishes; the app no longer uses up the 5 s iOS allows and gets killed with `0x8BADF00D` (#392, #399).
* New `setIOSBackgroundRefreshEnabled` / `isIOSBackgroundRefreshEnabled`; nothing is scheduled when the refresh identifier is missing from Info.plist (idea of upstream PR #402).
* iOS 26+: new `startIOSContinuedProcessing`, `updateIOSContinuedProcessing`, `stopIOSContinuedProcessing`, `iOSContinuedProcessingState` and `TaskHandler.onIOSContinuedProcessingExpired` (BGContinuedProcessingTask, #381).
* The CocoaPods podspec asks for iOS 13, like Swift Package Manager (#364). Every iOS platform call answers.

## 0.2.0

Android and iOS are now part of this package, and 10 problems behind 22 open issues of `flutter_foreground_task` 11.0.3 are fixed on Android. See "Fixed compared to flutter_foreground_task" in the README.

* New `ForegroundTaskOptions.androidExcludedPlugins`: plugins not to register in the service's engine (#353, #308, #326).
* A service whose task callback cannot be found (for example after an app update), or whose task never starts after 3 tries, stops instead of showing a notification with nothing behind it (#340, #366).
* New `isManufacturerBackgroundSettingsAvailable` and `openManufacturerBackgroundSettings()` for the "Autostart" / background screens of Xiaomi, Huawei, Honor, Oppo, Realme, OnePlus, Vivo, Samsung, Asus, Nokia and Letv (#343, #315).
* README: a guide for apps that stay connected (service type, battery killers, wake lock, plugins in the task, opening the app again, why the task runs on the UI thread).

* Android 15: when `dataSync` (or `mediaProcessing`) runs out of time, a service that has other types keeps running with them instead of stopping (#350, #345).
* New `TaskHandler.onServiceTimeout(ForegroundServiceTypes type)`.
* New `updateService(serviceTypes: ...)`: change the types of the running service without a restart (idea of upstream PR #386).

* No more `ForegroundServiceDidNotStartInTimeException` when stop and start come close together (#316, #382).
* No more `SecurityException` crash when a service type's permission is missing; the allowed types are used (#320, #354).
* `stopWithTask` no longer stops the service when the app only goes to the background (#404).
* No boot receiver is added to apps any more; apps that use `autoRunOnBoot` declare it, and only boot-allowed types start at boot (#356, #334).
* The task engine is destroyed even if `onDestroy` hangs (#373); every platform call answers (#401); a task that never starts is recreated (#340, #327).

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
