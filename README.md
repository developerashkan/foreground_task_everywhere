# foreground_task_everywhere

[`flutter_foreground_task`](https://pub.dev/packages/flutter_foreground_task) on **Android, iOS, Windows, macOS and Linux** with one dependency and one API.

`flutter_foreground_task` runs a `TaskHandler` in an Android foreground service (and as far as iOS allows). On desktop it has no implementation. Add this package instead, and the **same code** also works on Windows, macOS and Linux:

- the `TaskHandler` runs in its own Dart isolate;
- **closing the window hides it**, and the task keeps running;
- a **tray icon (Windows) / menu bar item (macOS) / panel indicator (Linux)** takes the role of the notification: the title and text become its tooltip, and the notification buttons go into its menu, along with "Open" and "Quit";
- the app is kept out of **Efficiency mode (Windows 11) / App Nap (macOS)**, and with `allowWakeLock` it also keeps the computer from idle sleep (all three);
- `autoRunOnBoot` registers **launch at login**.

This is an unofficial companion package. It is not made by the authors of `flutter_foreground_task`.

## Install

```yaml
dependencies:
  foreground_task_everywhere: ^0.1.0
```

```dart
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
```

This package depends on `flutter_foreground_task` and re-exports its whole API. On Android and iOS that package does the work, exactly as before. On Windows, macOS and Linux this package registers itself as its implementation. If you already use `flutter_foreground_task`, you can keep your imports: only the dependency is new.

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

| | Android (upstream) | Windows | macOS | Linux |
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

Built on the public API of [`flutter_foreground_task`](https://github.com/Dev-hwang/flutter_foreground_task) by Dev-hwang (MIT). No code from that package is copied; this package depends on it.

## License

MIT
