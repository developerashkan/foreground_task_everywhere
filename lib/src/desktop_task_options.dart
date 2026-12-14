/// Desktop-only settings for `foreground_task_everywhere`.
///
/// `flutter_foreground_task` has no place for desktop options in its API, so
/// set them once with `ForegroundTaskDesktop.configure` before you call
/// `FlutterForegroundTask.startService`. All fields have sensible defaults,
/// so you only need this if you want to change something.
class DesktopTaskOptions {
  const DesktopTaskOptions({
    this.hideWindowOnClose = true,
    this.showOpenMenuItem = true,
    this.openMenuLabel = 'Open',
    this.showQuitMenuItem = true,
    this.quitMenuLabel = 'Quit',
    this.windowsTrayIconPath,
    this.macosStatusIconPath,
    this.linuxTrayIconPath,
    this.macosHideDockIconWhenHidden = false,
    this.windowsDisableEfficiencyMode = true,
    this.showSystemNotification = false,
  });

  /// While the service runs, closing the main window hides it instead of
  /// quitting the app, so the task keeps running. The window comes back when
  /// the tray / menu bar icon is clicked or `FlutterForegroundTask.launchApp`
  /// is called. The default is `true`.
  final bool hideWindowOnClose;

  /// Adds an item to the tray / menu bar menu that shows the window.
  final bool showOpenMenuItem;

  /// The label of the "open" menu item.
  final String openMenuLabel;

  /// Adds an item to the tray / menu bar menu that stops the service
  /// (calling `TaskHandler.onDestroy`) and quits the app. Without it, a user
  /// whose window is hidden has no way to quit, so keep it unless you add
  /// your own way out (for example a notification button).
  final bool showQuitMenuItem;

  /// The label of the "quit" menu item.
  final String quitMenuLabel;

  /// Windows: absolute path to an `.ico` file for the tray icon.
  /// The default is the icon of the app's executable.
  final String? windowsTrayIconPath;

  /// macOS: absolute path to an image (PNG or PDF, ideally a black template
  /// image about 18x18 pt) for the menu bar icon. The default is the app icon.
  final String? macosStatusIconPath;

  /// Linux: icon theme name or absolute path for the panel icon. The default
  /// is the window's icon name, or a generic application icon.
  final String? linuxTrayIconPath;

  /// macOS: also hide the Dock icon while the app is hidden, like a menu bar
  /// app. The default is `false`: with the default Flutter template
  /// (`applicationShouldTerminateAfterLastWindowClosed` returns `true`),
  /// switching to an accessory app can make AppKit quit it. Turn it on only
  /// if your AppDelegate returns `false` there.
  final bool macosHideDockIconWhenHidden;

  /// Windows 11: opt the process out of "Efficiency mode" (EcoQoS), which
  /// otherwise slows down hidden apps. The default is `true`.
  final bool windowsDisableEfficiencyMode;

  /// Also show a system notification (Windows notification, macOS
  /// Notification Center, Linux desktop notification) with the notification
  /// title and text: when the service starts and whenever the title or text
  /// changes. Clicking it is `onNotificationPressed`; on macOS and Linux the
  /// notification buttons are shown on it too (on Windows they stay in the
  /// tray menu). macOS asks the user for permission the first time. The
  /// default is `false`: the tray / menu bar icon alone is the quieter
  /// choice for a service that runs for hours.
  final bool showSystemNotification;

  Map<String, dynamic> toJson() => {
    'hideWindowOnClose': hideWindowOnClose,
    'showOpenMenuItem': showOpenMenuItem,
    'openMenuLabel': openMenuLabel,
    'showQuitMenuItem': showQuitMenuItem,
    'quitMenuLabel': quitMenuLabel,
    'windowsTrayIconPath': windowsTrayIconPath,
    'macosStatusIconPath': macosStatusIconPath,
    'linuxTrayIconPath': linuxTrayIconPath,
    'macosHideDockIconWhenHidden': macosHideDockIconWhenHidden,
    'windowsDisableEfficiencyMode': windowsDisableEfficiencyMode,
    'showSystemNotification': showSystemNotification,
  };
}
