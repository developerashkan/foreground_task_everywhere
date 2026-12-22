# foreground_task_everywhere

[![ci](https://github.com/developerashkan/foreground_task_everywhere/actions/workflows/ci.yml/badge.svg)](https://github.com/developerashkan/foreground_task_everywhere/actions/workflows/ci.yml)

**One foreground task API for Android, iOS, Windows, macOS and Linux, and the web while the page is open.** Write your `TaskHandler` once and it keeps running in the background on all five, and on the web it runs instead of throwing, with the API of [`flutter_foreground_task`](https://pub.dev/packages/flutter_foreground_task), so moving over takes a few minutes.

| Android | iOS | Windows | macOS | Linux | Web |
|:---:|:---:|:---:|:---:|:---:|:---:|
| ✅ foreground service | ✅ background refresh, continued processing (iOS 26) | ✅ tray app | ✅ menu bar app | ✅ panel indicator | ⚠️ while the page is open |

Every platform is tested in CI on every commit: Android 10, 14, 15, 16 and 17 emulators, the iOS simulator, Windows, macOS (Apple silicon and Intel), Linux and Chrome.

## Why this package

- **Cross-platform for real.** On desktop, closing the window hides it and the task keeps running; a tray icon (Windows), menu bar item (macOS) or panel indicator (Linux) takes the role of the notification, with its buttons in a menu; the app is kept out of Efficiency mode / App Nap; `autoRunOnBoot` becomes launch at login.
- **Open bugs of `flutter_foreground_task` fixed.** 24 problems behind 42 issues and pull requests, from the start/stop crash, the Android 15 time limit and Google Play rejections to iOS background refresh that never ran Dart code, `onDestroy` cut off on iOS and notification buttons that did nothing, each with a test on Android emulators or the iOS simulator. See the table below.
- **iOS that really runs your code in the background.** Background refresh now runs `onRepeatEvent` (and starts the task again if iOS had ended the app), `onDestroy` gets time to finish, and on iOS 26 `startIOSContinuedProcessing` keeps working in the background with a progress banner, the closest iOS has to a foreground service.
- **More from the notification.** A progress bar (`NotificationProgress`, with the Android 16 progress style, the taskbar on Windows and the Dock on macOS), sound that works, buttons that always arrive, a notification you can hide and show while the service runs, and real system notifications on desktop.
- **Built for the day the OS kills your task.** `getLastStop()` tells you how the last run ended (stopped, timed out, app closed, or killed without `onDestroy`), so a killed upload resumes from its checkpoint instead of starting over, and `getBackgroundCapabilities()` tells you what this device really allows (continuous, now and then, or only while open, and what can stop it). The kill case is tested by killing the app with `kill -9` on Android emulators in CI.
- **Made for apps that must stay connected**, such as a watch, Bluetooth or sensor companion: the service survives the Android 15 `dataSync` limit, manufacturer battery killers can be handled, and there is a guide (see "Staying connected").
- **Same API, one dependency.** Change the import and two lines of native setup; data saved with `saveData` is kept.

## Problems? Tell me

This package is actively maintained. The open issues of `flutter_foreground_task` in the table below are fixed, and new reports are fixed as they come. If something does not work for you, on any platform, please [open an issue](https://github.com/developerashkan/foreground_task_everywhere/issues) with your platform, OS version and a short example, and I will fix it.

The Dart API and the Android and iOS code started from `flutter_foreground_task` 11.0.3 by Dev-hwang (MIT). This package is not made by the authors of `flutter_foreground_task`.

## Fixed compared to flutter_foreground_task

Bugs of `flutter_foreground_task` 11.0.3 that are fixed in this package. Found another one? [Open an issue](https://github.com/developerashkan/foreground_task_everywhere/issues). Each one has a test that runs in CI, on Android emulators (Android 10, 14, 15, 16 and 17) or the iOS simulator.

| Upstream issue | What happened | What changed |
|---|---|---|
| [#316](https://github.com/Dev-hwang/flutter_foreground_task/issues/316), [#382](https://github.com/Dev-hwang/flutter_foreground_task/issues/382) | `ForegroundServiceDidNotStartInTimeException` crash when a stop and a start (or restart) came close together | The start/stop command travels inside the service intent instead of shared preferences, and a start always reaches `startForeground()` before a stop |
| [#320](https://github.com/Dev-hwang/flutter_foreground_task/issues/320), [#354](https://github.com/Dev-hwang/flutter_foreground_task/issues/354), [#342](https://github.com/Dev-hwang/flutter_foreground_task/issues/342) | `SecurityException` crash on Android 14+ when the permission of one service type was missing or revoked | The service starts with the types that are allowed. If none is, `startService` returns a failure instead of crashing |
| [#404](https://github.com/Dev-hwang/flutter_foreground_task/issues/404), [#359](https://github.com/Dev-hwang/flutter_foreground_task/issues/359), [#369](https://github.com/Dev-hwang/flutter_foreground_task/issues/369) | `stopWithTask: true` stopped the service as soon as the app went to the background or the screen turned off | It now stops only when the app's UI is really closed (finished or swiped away) |
| [#356](https://github.com/Dev-hwang/flutter_foreground_task/issues/356), [#334](https://github.com/Dev-hwang/flutter_foreground_task/issues/334), [#335](https://github.com/Dev-hwang/flutter_foreground_task/issues/335) | Google Play rejected apps targeting Android 15 for a `BOOT_COMPLETED` receiver with restricted service types, even with `autoRunOnBoot` off; app stores reported "self-starting" | The package no longer adds a boot receiver. Apps that use `autoRunOnBoot` declare it, and at boot only the types Android 15 allows are started |
| [#373](https://github.com/Dev-hwang/flutter_foreground_task/issues/373) | "Too many receivers" crash after many restarts | The task's engine is destroyed even if `onDestroy` never finishes (after 5 s) |
| [#401](https://github.com/Dev-hwang/flutter_foreground_task/issues/401) | `sendData`, `launchApp`, `minimizeApp`, `wakeUpScreen` and `setOnLockScreenVisibility` never answered, so every call left a pending `Future` | Every call answers |
| [#340](https://github.com/Dev-hwang/flutter_foreground_task/issues/340), [#327](https://github.com/Dev-hwang/flutter_foreground_task/issues/327), [#366](https://github.com/Dev-hwang/flutter_foreground_task/issues/366) | A task whose Dart side never started, or whose stored callback no longer matched the app after an update, left a notification with nothing behind it; a late `start` threw `MissingPluginException` | A watchdog recreates the task (up to 3 times) if it does not start within 20 s; after that, or when the callback is gone, the service stops. A late `start` is answered |
| [#350](https://github.com/Dev-hwang/flutter_foreground_task/issues/350), [#345](https://github.com/Dev-hwang/flutter_foreground_task/issues/345), [PR #386](https://github.com/Dev-hwang/flutter_foreground_task/pull/386) | On Android 15 a `dataSync` service is stopped after 6 hours in 24, even when it also has a type without a limit such as `connectedDevice`, and the types could only be changed by restarting the service | The service goes on with its other types and the new `TaskHandler.onServiceTimeout(type)` is called. `updateService(serviceTypes: ...)` changes the types of the running service |
| [#353](https://github.com/Dev-hwang/flutter_foreground_task/issues/353), [#308](https://github.com/Dev-hwang/flutter_foreground_task/issues/308), [#326](https://github.com/Dev-hwang/flutter_foreground_task/issues/326) | Every plugin of the app was registered in the service's engine, so plugins with process-wide state (JPush, IM SDKs...) broke when that engine was destroyed | `ForegroundTaskOptions(androidExcludedPlugins: [...])` keeps them out of it |
| [#343](https://github.com/Dev-hwang/flutter_foreground_task/issues/343), [#315](https://github.com/Dev-hwang/flutter_foreground_task/issues/315) | Phones from Xiaomi, Huawei, Oppo, Vivo, Samsung and others kill the service unless the user allows the app on the manufacturer's own screen, and there was no way to open it | `isManufacturerBackgroundSettingsAvailable` and `openManufacturerBackgroundSettings()` |
| [#322](https://github.com/Dev-hwang/flutter_foreground_task/issues/322), [#313](https://github.com/Dev-hwang/flutter_foreground_task/issues/313) | Notification buttons did nothing on some phones (Xiaomi HyperOS and others): `onNotificationButtonPressed` was not called | Presses go to a receiver declared in the manifest and named in the intent, instead of an implicit broadcast; each button always carries its current id |
| [#329](https://github.com/Dev-hwang/flutter_foreground_task/issues/329) | `playSound: true` played nothing, because the channel's default importance (`LOW`) never makes a sound | With `playSound`, the channel is created with at least `IMPORTANCE_DEFAULT`. Android keeps a channel's settings once created, so use a new `channelId` if an old one exists |
| [PR #394](https://github.com/Dev-hwang/flutter_foreground_task/pull/394) | No progress bar in the notification | `startService` / `updateService(notificationProgress: NotificationProgress(max: 100, progress: 40))`, `.indeterminate()`, `.none()` |
| [#301](https://github.com/Dev-hwang/flutter_foreground_task/issues/301) | `launchApp()` did nothing from the background: Android 10+ blocks it without "Display over other apps" | The app opens when Android allows it; otherwise a "tap to open" notification is shown (full screen where allowed). `launchApp()` returns which happened |
| [#317](https://github.com/Dev-hwang/flutter_foreground_task/issues/317) | `wakeUpScreen()` did nothing on HyperOS and other phones | The wake lock was released right after it was taken; it is now held for 3 s |
| [PR #403](https://github.com/Dev-hwang/flutter_foreground_task/pull/403) | `sendDataToMain` dropped data silently when the UI was closed | It returns `false` when nothing listens |
| [#306](https://github.com/Dev-hwang/flutter_foreground_task/issues/306) | No way to hide the notification while the service runs | `setAndroidNotificationVisible(false)`: the service runs on as a background service tied to the app's life; `setAndroidNotificationVisible(true)` (while the app is on screen) makes it a foreground service again |
| [#360](https://github.com/Dev-hwang/flutter_foreground_task/issues/360) | "Unable to instantiate receiver" crash: the app's manifest still named a plugin class that no longer existed | `startService` logs every `com.pravera.flutter_foreground_task` component left in the manifest, and fails with a clear message when this package's service is not declared |
| **iOS** [#398](https://github.com/Dev-hwang/flutter_foreground_task/issues/398), [#393](https://github.com/Dev-hwang/flutter_foreground_task/issues/393) | "No launch handler registered" crash when iOS started the app for a refresh before the plugin registered, and the registration the Flutter team asked to move for UIScene apps | The refresh task is registered when the plugin's code is loaded (`+load`), before launch finishes, and only when the identifier is in Info.plist |
| **iOS** [#374](https://github.com/Dev-hwang/flutter_foreground_task/issues/374) | Background app refresh only waited 25 seconds: no Dart code ran in the background | Each refresh runs the task's `onRepeatEvent` once. If iOS had ended the app while the service ran, the task is started again first (`TaskStarter.system`) |
| **iOS** [#392](https://github.com/Dev-hwang/flutter_foreground_task/issues/392), [#399](https://github.com/Dev-hwang/flutter_foreground_task/issues/399) | When the app was swiped away, `sleep(5)` blocked the main thread, so the async part of `onDestroy` never ran, and used up the 5 s iOS gives, so iOS killed the app (`0x8BADF00D`) | `onDestroy` gets up to 3 s with the main thread working, and the app returns as soon as it has finished |
| **iOS** [PR #402](https://github.com/Dev-hwang/flutter_foreground_task/pull/402) | Apps that only need the Android service still scheduled iOS refreshes | `setIOSBackgroundRefreshEnabled(false)`; nothing is scheduled either when the identifier is missing from Info.plist |
| **iOS** [#364](https://github.com/Dev-hwang/flutter_foreground_task/issues/364) | The CocoaPods and Swift Package Manager builds asked for different minimum iOS versions | Both need iOS 13 |
| **iOS** [#381](https://github.com/Dev-hwang/flutter_foreground_task/issues/381), [#349](https://github.com/Dev-hwang/flutter_foreground_task/issues/349) | No way to keep working in the background on iOS like an Android foreground service | iOS 26+: `startIOSContinuedProcessing(title:, subtitle:)` (BGContinuedProcessingTask), with progress, and `TaskHandler.onIOSContinuedProcessingExpired` |

## Install

```yaml
dependencies:
  foreground_task_everywhere: ^0.2.0
```

```dart
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
```

### Android

In `android/app/src/main/AndroidManifest.xml`, declare the service and the permissions of the [foreground service types](https://developer.android.com/develop/background-work/services/fgs/service-types) you use:

```xml
<manifest ...>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />

    <application ...>
        <service
            android:name="io.github.developerashkan.foreground_task_everywhere.service.ForegroundService"
            android:foregroundServiceType="dataSync"
            android:exported="false" />
    </application>
</manifest>
```

To use `autoRunOnBoot` or `autoRunOnMyPackageReplaced`, also add the boot receiver (this package does not add it for you, see [#356](https://github.com/Dev-hwang/flutter_foreground_task/issues/356)):

```xml
<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />

<application ...>
    <receiver
        android:name="io.github.developerashkan.foreground_task_everywhere.service.RebootReceiver"
        android:exported="true">
        <intent-filter>
            <action android:name="android.intent.action.BOOT_COMPLETED" />
            <action android:name="android.intent.action.MY_PACKAGE_REPLACED" />
            <action android:name="android.intent.action.QUICKBOOT_POWERON" />
        </intent-filter>
    </receiver>
</application>
```

#### Which service type?

Android 15 lets `dataSync` and `mediaProcessing` run only 6 hours in 24 (the count restarts when the app comes to the front). Other types have no such limit. For an app that stays connected to a watch or another Bluetooth device, use `connectedDevice` (declare `FOREGROUND_SERVICE_CONNECTED_DEVICE` and have a Bluetooth permission such as `BLUETOOTH_CONNECT` granted). If you start with `dataSync` too, the service keeps running with `connectedDevice` when the `dataSync` time is up, and `onServiceTimeout` tells your task.

### Staying connected (watch, Bluetooth, sensors)

For an app that must stay connected for hours, such as a watch companion:

- **Service type.** Use `connectedDevice` (see "Which service type?" above); it has no time limit on Android 15.
- **Manufacturer battery killers.** Xiaomi, Huawei, Oppo, Vivo, Samsung and others stop background apps, foreground services included, unless the user allows the app on their own screen ([#343](https://github.com/Dev-hwang/flutter_foreground_task/issues/343), [dontkillmyapp.com](https://dontkillmyapp.com)). Explain why, then open it:

  ```dart
  if (await FlutterForegroundTask.isManufacturerBackgroundSettingsAvailable) {
    await FlutterForegroundTask.openManufacturerBackgroundSettings();
  }
  // Also: FlutterForegroundTask.requestIgnoreBatteryOptimization()
  ```

- **Wake lock.** `allowWakeLock` (default `true`) keeps the CPU on for as long as the service runs, which costs battery. Bluetooth data wakes the CPU by itself, so a Bluetooth app can usually set `allowWakeLock: false`. Keep it on if `onRepeatEvent` must fire on time while the screen is off. `allowWifiLock` is only for apps that stream over Wi-Fi.
- **Plugins in the task.** The task runs in its own Flutter engine, which has no Activity. Do what needs one (permission prompts, asking to turn Bluetooth on, scanning UI) in the app's UI, and keep connecting, reading and notifications in the task ([#341](https://github.com/Dev-hwang/flutter_foreground_task/issues/341)). Plugins that keep process-wide state and break when a second engine goes away can be left out of the task's engine with `ForegroundTaskOptions(androidExcludedPlugins: [...])` ([#353](https://github.com/Dev-hwang/flutter_foreground_task/issues/353)).
- **Opening the app again** while the service runs ([#365](https://github.com/Dev-hwang/flutter_foreground_task/issues/365)). The service keeps running when the UI closes. When the UI opens again, attach to it instead of starting it a second time:

  ```dart
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.addTaskDataCallback(onDataFromTask);
  if (await FlutterForegroundTask.isRunningService) {
    FlutterForegroundTask.sendDataToTask('ui-opened'); // the task can answer with its state
  } else {
    await FlutterForegroundTask.startService(/* ... */);
  }
  ```

- **Show progress instead of a static text**, and hide the notification when the user does not need it:

  ```dart
  FlutterForegroundTask.updateService(
    notificationText: 'Syncing 40 of 100',
    notificationProgress: const NotificationProgress(max: 100, progress: 40),
  );
  // NotificationProgress.indeterminate() while waiting, NotificationProgress.none() to remove it

  await FlutterForegroundTask.setAndroidNotificationVisible(false); // runs on as a background service
  await FlutterForegroundTask.setAndroidNotificationVisible(true); // foreground again; only while the app is on screen
  ```

  Hidden, Android treats the service like any background work and stops it soon after the app leaves the screen. Use it for "only while the app is open" modes, not to hide a long-running service.

- **Why the task runs on the UI thread.** Since Flutter 3.29, Android runs every Flutter engine's Dart code on the app's main thread, and Flutter 3.47 offers no way to turn that off. A background isolate would not help a Bluetooth app: Flutter only delivers messages from plugins to the main isolate of an engine, so Bluetooth data would never reach it. Keep the task's work light and move heavy processing to `Isolate.run` ([#352](https://github.com/Dev-hwang/flutter_foreground_task/issues/352)).

### iOS

In `ios/Runner/Info.plist`:

```xml
<key>BGTaskSchedulerPermittedIdentifiers</key>
<array>
    <string>io.github.developerashkan.foreground_task_everywhere.refresh</string>
</array>
<key>UIBackgroundModes</key>
<array>
    <string>fetch</string>
</array>
```

Background refresh: iOS wakes the app now and then (every 15 minutes at best, as iOS decides, and not at all if the user turned Background App Refresh off) and the task's `onRepeatEvent` runs once. It is not a running service: on iOS a task only runs continuously while the app is on screen or in a short time after. Not needed (an Android-only service)? Call `FlutterForegroundTask.setIOSBackgroundRefreshEnabled(false)`.

**iOS 26+, continued processing.** For work the user starts and expects to finish (an export, an upload, a long sync), iOS can keep the app running in the background and shows its progress in a system banner. Add this identifier too (the `$(PRODUCT_BUNDLE_IDENTIFIER)` part is filled in by Xcode):

```xml
<string>$(PRODUCT_BUNDLE_IDENTIFIER).foreground_task_everywhere.continued.*</string>
```

and `<string>processing</string>` to `UIBackgroundModes`. Then, right after the user's action, while the app is on screen:

```dart
final String? error = await FlutterForegroundTask.startIOSContinuedProcessing(
  title: 'Exporting', subtitle: '0 of 120 photos');
// error is null when iOS accepted it, otherwise it says why
FlutterForegroundTask.updateIOSContinuedProcessing(progress: 0.4, subtitle: '48 of 120 photos');
FlutterForegroundTask.stopIOSContinuedProcessing(); // when done
```

The progress calls work from the `TaskHandler` too. iOS can still end it early; `TaskHandler.onIOSContinuedProcessingExpired()` then runs. It ends by itself when the service stops.

In `ios/Runner/AppDelegate.swift`, let the task use your plugins:

```swift
import foreground_task_everywhere

// in application(_:didFinishLaunchingWithOptions:)
SwiftFlutterForegroundTaskPlugin.setPluginRegistrantCallback { registry in
  GeneratedPluginRegistrant.register(with: registry)
}
UNUserNotificationCenter.current().delegate = self
```

### Moving from flutter_foreground_task

1. Replace the dependency `flutter_foreground_task` with `foreground_task_everywhere`.
2. Replace `import 'package:flutter_foreground_task/flutter_foreground_task.dart'` with `import 'package:foreground_task_everywhere/foreground_task_everywhere.dart'`. Classes, methods and callbacks are the same.
3. Android: the service name becomes `io.github.developerashkan.foreground_task_everywhere.service.ForegroundService`. If you use `autoRunOnBoot`, add the boot receiver above. Remove every `com.pravera.flutter_foreground_task...` entry from your `AndroidManifest.xml`: those classes are gone, and Android crashes the app with "Unable to instantiate receiver" when it starts one ([#360](https://github.com/Dev-hwang/flutter_foreground_task/issues/360)). `startService` writes such leftovers to the log (tag `ForegroundTaskManifest`), and fails with a clear message instead of timing out when this package's service is not declared.
4. iOS: the refresh identifier becomes `io.github.developerashkan.foreground_task_everywhere.refresh`, and the Swift module is `foreground_task_everywhere`.

Data saved with `saveData` is kept.

### Web

Nothing to set up; it also builds with `--wasm`. To show the notification, ask for permission first with `FlutterForegroundTask.requestNotificationPermission()` (browsers only allow that after a click). See what the web can and cannot do in "What each platform really does".

### Linux

Linux needs `libayatana-appindicator3-1` (or `libappindicator3-1`) at run time for the panel icon. On GNOME it also needs the AppIndicator extension, which Ubuntu enables by default. Without them the task still runs, but there is no icon and closing the window quits the app.

## Use

Write your task exactly as the `flutter_foreground_task` README describes:

```dart
@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(MyTaskHandler());
}

FlutterForegroundTask.init(
  androidNotificationOptions: AndroidNotificationOptions(
    channelId: 'my_task',
    channelName: 'My task',
  ),
  iosNotificationOptions: const IOSNotificationOptions(),
  foregroundTaskOptions: ForegroundTaskOptions(
    eventAction: ForegroundTaskEventAction.repeat(5000),
    allowWakeLock: true,   // desktop: keep the computer from idle sleep
    autoRunOnBoot: true,   // desktop: launch at login
  ),
);

await FlutterForegroundTask.startService(
  notificationTitle: 'Syncing',
  notificationText: 'Waiting for changes',
  notificationButtons: const [NotificationButton(id: 'pause', text: 'Pause')],
  callback: startCallback,
);
```

`updateService`, `stopService`, `sendDataToTask`, `sendDataToMain`, `saveData` / `getData`, `minimizeApp` (hides the window) and `launchApp` (shows it) all work, from the UI and from inside the task.

### Desktop options

These are optional. Call `configure` before `startService`:

```dart
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';

ForegroundTaskDesktop.configure(const DesktopTaskOptions(
  hideWindowOnClose: true,             // close = hide while the task runs
  quitMenuLabel: 'Quit',               // keep a way out for the user
  windowsTrayIconPath: r'C:\path\icon.ico',
  macosStatusIconPath: '/path/to/template.png',
  macosHideDockIconWhenHidden: false,  // see the API docs first
  showSystemNotification: true,        // a system notification on start and when the text changes
));
```

`notificationProgress` works on desktop too: the bar is shown on the taskbar button (Windows) or the Dock icon (macOS), and the percentage in the tray / menu bar tooltip and menu (all three).

### When the task is killed: checkpoint and resume

Starting the task is the easy part. What decides whether it works in production is what happens when the task is killed halfway through: by the OS when memory runs out, by a phone maker's battery manager, by "Force stop", or by the user swiping the app away on iOS. Then `onDestroy` does not run (or gets a few seconds at most), so:

1. **Save progress as you go**, not only in `onDestroy`.
2. **Make each step safe to repeat** (idempotent): an upload chunk that is sent twice must not be stored twice, for example by sending its offset or an id the server checks.
3. **At start, ask how the last run ended** and resume from the checkpoint.

```dart
class UploadHandler extends TaskHandler {
  int _offset = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
    // After a kill (or a restart by the system), pick up where the last run
    // got to. The server ignores chunks it already has.
    _offset = await FlutterForegroundTask.getData<int>(key: 'upload.offset') ?? 0;
    if (last?.reason == ServiceStopReason.killed) {
      // e.g. log it, or check with the server what it really received
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) async {
    final int sent = await uploadChunk(from: _offset); // idempotent per offset
    _offset += sent;
    await FlutterForegroundTask.saveData(key: 'upload.offset', value: _offset);
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
```

`getLastStop()` gives the reason and when it happened: `stopped` (`stopService`), `timeout` (an Android time limit), `appTerminated` (swiped away on iOS, removed from recent apps on Android with `stopWithTask`; `onDestroy` ran) or `killed` (no `onDestroy`; the time is the last moment the task was seen running). The UI can call it too, for example to show "the upload was interrupted".

To plan for less instead of assuming every platform is Android, ask the device:

```dart
final BackgroundCapabilities c = await FlutterForegroundTask.getBackgroundCapabilities();
if (c.limits.contains(BackgroundLimit.manufacturerMayStop)) {
  // Explain, then: FlutterForegroundTask.openManufacturerBackgroundSettings();
}
if (c.mode != BackgroundMode.continuous && c.continuedProcessing) {
  // iOS 26: start the upload with startIOSContinuedProcessing while on screen.
}
```

Test it the way it fails: kill the app while it works (`adb shell am kill` does not touch a foreground service; use `adb shell kill -9 <pid>`, or swipe the app away on iOS) and check that the next run resumes.

### After launch at login

The task does not resume by itself after a restart. Your app starts with a flag, and you can start the service again:

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initForegroundTask();
  if (await ForegroundTaskDesktop.wasLaunchedAtLogin()) {   // Windows only
    await startMyService();
  }
  runApp(const MyApp());
}
```

## What each platform really does

A foreground service is an Android concept. iOS and the desktop systems have no direct equivalent, so here is exactly what you get:

| | Android | iOS | Windows | macOS | Linux | Web |
|---|---|---|---|---|---|---|
| Task keeps running when the UI is closed | ✅ | partly² | ✅ window is hidden | ✅ app is hidden (Cmd+H) | ✅ window is hidden¹ | ❌ stops when the tab is closed; ✅ in a background tab³ |
| Persistent indicator | notification | notification; progress banner (iOS 26) | tray icon + menu | menu bar item + menu | AppIndicator + menu | – |
| Notification buttons | ✅ | ✅ | ✅ menu items | ✅ menu items | ✅ menu items | ❌ |
| Notification press | ✅ | ✅ | ✅ tray click | ✅ item click | ✅ "Open" item / middle click | ✅ if notifications are allowed |
| Notification progress bar | ✅ (Android 16: progress style) | – | ✅ taskbar button + tooltip | ✅ Dock icon + tooltip | ✅ in the menu and title | in the notification title |
| Protected from throttling | ✅ | – | ✅ Efficiency mode off | ✅ App Nap off | – (no such throttling) | ✅ repeat events from a Web Worker; a Web Lock keeps Chromium from freezing the tab |
| `allowWakeLock` | ✅ | – | ✅ `SetThreadExecutionState` | ✅ `NSProcessInfo` activity | ✅ `gtk_application_inhibit` | – |
| `autoRunOnBoot` | restarts the service | – | launch at login (`HKCU\…\Run`) | launch at login (`SMAppService`, macOS 13+) | launch at login (XDG autostart) | – |
| `wasLaunchedAtLogin` | – | – | ✅ | ❌ always `false` | ✅ | – |
| Task restarted if it crashes (`allowAutoRestart`) | ✅ | – | ✅ up to 5 times | ✅ up to 5 times | ✅ up to 5 times | – |
| Survives the app being quit or killed | partly | started again by background refresh if iOS ended the app, not after a force-quit | ❌ | ❌ | ❌ | ❌ |
| Swiped away / force-quit by the user | keeps running (stops with `stopWithTask`) | ends; `onDestroy` gets about 3 s; no background launch until the user opens the app again | – | – | – | closing the tab: `onDestroy` is called but not waited for |
| `getBackgroundCapabilities()` | continuous, with this phone's limits | periodic, or none when refresh is off; continued processing on iOS 26 | continuous | continuous | continuous | none (only while the page is open) |
| `getLastStop()` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ (a closed tab is `appTerminated`) |
| System notification | ✅ | ✅ | ✅ with `showSystemNotification` | ✅ with `showSystemNotification` (with buttons) | ✅ with `showSystemNotification` (with buttons, libnotify) | ✅ if the user allowed notifications (no buttons) |

¹ Only when the panel indicator is available (see Install).
² iOS runs the task while the app is on screen and for a short time after. In the background, background refresh runs `onRepeatEvent` now and then (as iOS decides), and on iOS 26 `startIOSContinuedProcessing` keeps it running for work the user started.
³ On the web the task runs in the page, so it ends when the tab is closed, the browser quits or the page is reloaded; nothing runs after that, not even in an installed PWA (a service worker could run JavaScript now and then, but not your Dart `TaskHandler`). In a background tab Chromium slows page timers down to once a minute, so the repeat events come from a small Web Worker instead. On iOS and Safari the page is suspended soon after it is hidden.

The task lives as long as your app's process. It is **not** a Windows service or a launchd daemon: if the user quits the app (the "Quit" menu item, Cmd+Q, Task Manager), the task stops. That keeps the model simple and matches what users expect from tray apps.

## How it works

- `startService` spawns a Dart isolate that runs your callback. `BackgroundIsolateBinaryMessenger` is set up in it, so the task can use plugins (`shared_preferences`, HTTP, …).
- The repeat timer follows the Android implementation: `once` fires right after `onStart`, and `repeat(ms)` waits one interval before the first event.
- Calls the task makes (`updateService`, `stopService`, …) are forwarded to the main isolate, which owns the native side.
- Windows: a C++ plugin uses `Shell_NotifyIcon`, a top-level window procedure delegate that turns `WM_CLOSE` into a hide, `SetThreadExecutionState`, `SetProcessInformation(ProcessPowerThrottling)` and the `Run` registry key. Entries the plugin wrote are removed on `stopService`.
- macOS: a Swift plugin uses `NSStatusItem`, a window delegate that turns close into hiding the app (`NSApp.hide`), `ProcessInfo.beginActivity` and `SMAppService.mainApp`.
- Linux: a GTK plugin loads libayatana-appindicator at run time, turns `delete-event` into a hide, and uses `gtk_application_inhibit` and `~/.config/autostart`.

## Status

- **Android:** every fix above has an integration test that runs in CI on Android 10 (API 29), 14 (API 34), 15 (API 35), 16 (API 36) and 17 (API 37, with the app targeting 37) emulators; Android 15 runs with a shortened `dataSync` time limit to test the timeout.
- **iOS:** the integration test and the iOS fixes above pass in CI on the iOS simulator (refresh and app termination are simulated there, since the simulator cannot be made to run a real background refresh on demand). Continued processing is compiled with the iOS 26 SDK; it was not tried on a real device.
- **Windows:** tested on Windows Server 2022 with the integration test and the example app (debug and release), and in CI on `windows-latest`.
- **macOS:** the integration test passes in CI on `macos-latest` (Apple silicon) and `macos-15-intel`.
- **Linux:** the integration test passes in CI on `ubuntu-latest` under Xvfb.
- The kill case runs in CI on every Android emulator: the app is killed with `kill -9` while the task works, and the next launch must see `killed` and resume from the checkpoint. On iOS the simulator test covers the swipe-away (`appTerminated`) and iOS ending the app in the background (`killed`).
- Desktop system notifications and progress are checked in CI by reading back what the native side showed; clicking a real notification was not tried by hand.
- Clicking the real tray icon and menu was tested by hand on Windows only. The manufacturer settings screens (Xiaomi, Samsung...) were not tested on those phones.
- **Web runs the task only while the page is open**, on purpose: a browser cannot keep work running after the tab is closed, and this package does not pretend otherwise (`getBackgroundCapabilities()` says `none`). It is there so an app that also runs on the web works instead of throwing, and so a page left open in the background keeps its repeat events. The web code is tested in Chrome in CI; that the Web Worker keeps repeat events going in a hidden tab, and the notification itself, were not tested.

## Credits

The Dart API and the Android and iOS code come from [`flutter_foreground_task`](https://github.com/Dev-hwang/flutter_foreground_task) by Dev-hwang (MIT, see LICENSE). Thank you! More guides from that package: [notification icon](documentation/customize_notification_icon.md), [models](documentation/models_documentation.md), [utilities](documentation/utility_documentation.md).

## License

MIT
