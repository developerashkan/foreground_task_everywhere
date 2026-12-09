# foreground_task_everywhere

Foreground tasks on **Android, iOS, Windows, macOS and Linux** with one dependency and the API of [`flutter_foreground_task`](https://pub.dev/packages/flutter_foreground_task).

A `TaskHandler` keeps running while your app is in the background: in an Android foreground service, as far as iOS allows, and on desktop in its own Dart isolate while the window is closed.

On desktop:

- **closing the window hides it**, and the task keeps running;
- a **tray icon (Windows) / menu bar item (macOS) / panel indicator (Linux)** takes the role of the notification: the title and text become its tooltip, and the notification buttons go into its menu, along with "Open" and "Quit";
- the app is kept out of **Efficiency mode (Windows 11) / App Nap (macOS)**, and with `allowWakeLock` it also keeps the computer from idle sleep (all three);
- `autoRunOnBoot` registers **launch at login**.

The Dart API and the Android and iOS code started from `flutter_foreground_task` 11.0.3 by Dev-hwang (MIT), and are maintained here so that their open bugs can be fixed. This package is not made by the authors of `flutter_foreground_task`.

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
3. Android: the service name becomes `io.github.developerashkan.foreground_task_everywhere.service.ForegroundService`.
4. iOS: the refresh identifier becomes `io.github.developerashkan.foreground_task_everywhere.refresh`, and the Swift module is `foreground_task_everywhere`.

Data saved with `saveData` is kept.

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
));
```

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

A foreground service is an Android concept. Desktop systems have no direct equivalent, so here is exactly what you get:

| | Android | Windows | macOS | Linux |
|---|---|---|---|---|
| Task keeps running when the UI is closed | ✅ | ✅ window is hidden | ✅ app is hidden (Cmd+H) | ✅ window is hidden¹ |
| Persistent indicator | notification | tray icon + menu | menu bar item + menu | AppIndicator + menu |
| Notification buttons | ✅ | ✅ menu items | ✅ menu items | ✅ menu items |
| Notification press | ✅ | ✅ tray click | ✅ item click | ✅ "Open" item / middle click |
| Protected from throttling | ✅ | ✅ Efficiency mode off | ✅ App Nap off | – (no such throttling) |
| `allowWakeLock` | ✅ | ✅ `SetThreadExecutionState` | ✅ `NSProcessInfo` activity | ✅ `gtk_application_inhibit` |
| `autoRunOnBoot` | restarts the service | launch at login (`HKCU\…\Run`) | launch at login (`SMAppService`, macOS 13+) | launch at login (XDG autostart) |
| `wasLaunchedAtLogin` | – | ✅ | ❌ always `false` | ✅ |
| Task restarted if it crashes (`allowAutoRestart`) | ✅ | ✅ up to 5 times | ✅ up to 5 times | ✅ up to 5 times |
| Survives the app being quit or killed | partly | ❌ | ❌ | ❌ |
| System toast notification | ✅ | ❌ (tooltip only) | ❌ (tooltip only) | ❌ (menu header only) |

¹ Only when the panel indicator is available (see Install).

The task lives as long as your app's process. It is **not** a Windows service or a launchd daemon: if the user quits the app (the "Quit" menu item, Cmd+Q, Task Manager), the task stops. That keeps the model simple and matches what users expect from tray apps.

## How it works

- `startService` spawns a Dart isolate that runs your callback. `BackgroundIsolateBinaryMessenger` is set up in it, so the task can use plugins (`shared_preferences`, HTTP, …).
- The repeat timer follows the Android implementation: `once` fires right after `onStart`, and `repeat(ms)` waits one interval before the first event.
- Calls the task makes (`updateService`, `stopService`, …) are forwarded to the main isolate, which owns the native side.
- Windows: a C++ plugin uses `Shell_NotifyIcon`, a top-level window procedure delegate that turns `WM_CLOSE` into a hide, `SetThreadExecutionState`, `SetProcessInformation(ProcessPowerThrottling)` and the `Run` registry key. Entries the plugin wrote are removed on `stopService`.
- macOS: a Swift plugin uses `NSStatusItem`, a window delegate that turns close into hiding the app (`NSApp.hide`), `ProcessInfo.beginActivity` and `SMAppService.mainApp`.
- Linux: a GTK plugin loads libayatana-appindicator at run time, turns `delete-event` into a hide, and uses `gtk_application_inhibit` and `~/.config/autostart`.

## Status

- **Windows:** tested on Windows Server 2022 with the integration test and the example app (debug and release), and in CI on `windows-latest`.
- **macOS:** the integration test passes in CI on `macos-latest` (Apple silicon) and `macos-15-intel`.
- **Linux:** the integration test passes in CI on `ubuntu-latest` under Xvfb.
- The CI integration test starts a task, checks repeat events, data both ways, hide/show of the window and stop. Clicking the real tray icon and menu was tested by hand on Windows only.
- **Web is not supported, on purpose.** A browser tab cannot keep work running after it is closed, hidden tabs are throttled to about one timer per minute, and there is no persistent indicator. A "foreground task" on the web would promise something the browser does not allow.

## Credits

The Dart API and the Android and iOS code come from [`flutter_foreground_task`](https://github.com/Dev-hwang/flutter_foreground_task) by Dev-hwang (MIT, see LICENSE). Thank you! More guides from that package: [notification icon](documentation/customize_notification_icon.md), [models](documentation/models_documentation.md), [utilities](documentation/utility_documentation.md).

## License

MIT
