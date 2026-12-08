# foreground_task_desktop

Windows and macOS support for [`flutter_foreground_task`](https://pub.dev/packages/flutter_foreground_task).

`flutter_foreground_task` runs a `TaskHandler` in an Android foreground service (and as far as iOS allows). On desktop it has no implementation. Add this package and the **same code** works on Windows and macOS:

- the `TaskHandler` runs in its own Dart isolate;
- **closing the window hides it**, and the task keeps running;
- a **tray icon (Windows) / menu bar item (macOS)** takes the role of the notification: the title and text become its tooltip, and the notification buttons go into its menu, along with "Open" and "Quit";
- the app is kept out of **Efficiency mode (Windows 11) / App Nap (macOS)**, and with `allowWakeLock` it also keeps the computer from idle sleep;
- `autoRunOnBoot` registers **launch at login**.

This is an unofficial companion package. It is not made by the authors of `flutter_foreground_task`.

## Install

```yaml
dependencies:
  flutter_foreground_task: ^11.0.3
  foreground_task_desktop: ^0.1.0
```

That is all: on Windows and macOS this package registers itself as the implementation of `flutter_foreground_task`. On Android and iOS nothing changes.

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
import 'package:foreground_task_desktop/foreground_task_desktop.dart';

ForegroundTaskDesktop.configure(const DesktopTaskOptions(
  hideWindowOnClose: true,             // close = hide while the task runs
  quitMenuLabel: 'Quit',               // keep a way out for the user
  windowsTrayIconPath: r'C:\path\icon.ico',
  macosStatusIconPath: '/path/to/template.png',
  macosHideDockIconWhenHidden: true,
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

| | Android (upstream) | Windows | macOS |
|---|---|---|---|
| Task keeps running when the UI is closed | ✅ | ✅ window is hidden | ✅ window is hidden |
| Persistent indicator | notification | tray icon + menu | menu bar item + menu |
| Notification buttons | ✅ | ✅ menu items | ✅ menu items |
| Notification press | ✅ | ✅ tray click | ✅ item click |
| Protected from throttling | ✅ | ✅ Efficiency mode off | ✅ App Nap off |
| `allowWakeLock` | ✅ | ✅ `SetThreadExecutionState` | ✅ `NSProcessInfo` activity |
| `autoRunOnBoot` | restarts the service | launch at login (`HKCU\…\Run`) | launch at login (`SMAppService`, macOS 13+) |
| `wasLaunchedAtLogin` | – | ✅ | ❌ always `false` |
| Task restarted if it crashes (`allowAutoRestart`) | ✅ | ✅ up to 5 times | ✅ up to 5 times |
| Survives the app being quit or killed | partly | ❌ | ❌ |
| System toast notification | ✅ | ❌ (tooltip only) | ❌ (tooltip only) |

The task lives as long as your app's process. It is **not** a Windows service or a launchd daemon: if the user quits the app (the "Quit" menu item, Cmd+Q, Task Manager), the task stops. That keeps the model simple and matches what users expect from tray apps.

## How it works

- `startService` spawns a Dart isolate that runs your callback. `BackgroundIsolateBinaryMessenger` is set up in it, so the task can use plugins (`shared_preferences`, HTTP, …).
- The repeat timer follows the Android implementation: `once` fires right after `onStart`, and `repeat(ms)` waits one interval before the first event.
- Calls the task makes (`updateService`, `stopService`, …) are forwarded to the main isolate, which owns the native side.
- Windows: a C++ plugin uses `Shell_NotifyIcon`, a top-level window procedure delegate that turns `WM_CLOSE` into a hide, `SetThreadExecutionState`, `SetProcessInformation(ProcessPowerThrottling)` and the `Run` registry key. Entries the plugin wrote are removed on `stopService`.
- macOS: a Swift plugin uses `NSStatusItem`, a window delegate that turns close into `orderOut`, `ProcessInfo.beginActivity` and `SMAppService.mainApp`.

## Status

- **Windows:** tested on Windows Server 2022 with the integration test and the example app, in debug and release builds.
- **macOS:** the code is written but **not yet compiled or tested**; CI on a macOS runner is set up for that. Treat macOS as experimental until it passes.
- Linux and web are not supported (yet).

## Credits

Built on the public API of [`flutter_foreground_task`](https://github.com/Dev-hwang/flutter_foreground_task) by Dev-hwang (MIT). No code from that package is copied; this package depends on it.

## License

MIT
