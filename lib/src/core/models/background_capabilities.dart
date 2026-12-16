/// How the platform lets the task run while the app is not on screen.
enum BackgroundMode {
  /// Without a break, as long as the service runs: an Android foreground
  /// service, or a desktop app that keeps running in the tray / menu bar /
  /// panel.
  continuous,

  /// Now and then, when the OS decides: iOS background app refresh (often a
  /// few times a day, sometimes not at all).
  periodic,

  /// Only while the app is open.
  none,
}

/// Something on this device that can stop or delay background work.
enum BackgroundLimit {
  /// Android: the app is under battery optimization. Android may delay the
  /// work in Doze, and the restart after a kill may be late. Ask with
  /// `FlutterForegroundTask.requestIgnoreBatteryOptimization()`.
  batteryOptimized,

  /// Android: the phone maker (Xiaomi, Huawei, Oppo, Vivo, Samsung and
  /// others) has its own battery manager that stops background apps, a
  /// foreground service included, unless the user allows the app on the
  /// maker's own screen. Whether the user already did cannot be read; open it
  /// with `FlutterForegroundTask.openManufacturerBackgroundSettings()`.
  manufacturerMayStop,

  /// iOS: background app refresh is off for this app (Settings, Low Power
  /// Mode or a device restriction), turned off with
  /// `setIOSBackgroundRefreshEnabled(false)`, or its identifier is not in
  /// Info.plist. The task then runs only while the app is open.
  backgroundRefreshOff,
}

/// What background work this device allows. See
/// [FlutterForegroundTask.getBackgroundCapabilities].
class BackgroundCapabilities {
  const BackgroundCapabilities({
    required this.mode,
    this.continuedProcessing = false,
    this.limits = const [],
  });

  /// How the task runs while the app is not on screen.
  final BackgroundMode mode;

  /// iOS 26+: [FlutterForegroundTask.startIOSContinuedProcessing] can keep a
  /// user-started job (an upload, an export) running in the background.
  final bool continuedProcessing;

  /// What can stop or delay the work here. Empty when nothing is known to.
  final List<BackgroundLimit> limits;

  /// [mode] is [BackgroundMode.continuous] and no [limits] are known. Even
  /// then the user can stop the app, and the OS can kill it when memory runs
  /// out: keep work resumable (see [FlutterForegroundTask.getLastStop]).
  bool get isContinuous =>
      mode == BackgroundMode.continuous && limits.isEmpty;

  @override
  String toString() => 'BackgroundCapabilities(${mode.name}, '
      'continuedProcessing: $continuedProcessing, '
      'limits: ${limits.map((l) => l.name).toList()})';
}
