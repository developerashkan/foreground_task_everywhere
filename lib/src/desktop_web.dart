import 'desktop_task_options.dart';

/// Stands in for the desktop implementation in web builds, so code that
/// calls [ForegroundTaskDesktop.configure] compiles for every platform
/// without importing `dart:isolate`. On the web these calls do nothing.
class ForegroundTaskDesktop {
  ForegroundTaskDesktop._();

  /// Never called on the web (the web uses `ForegroundTaskWeb`).
  static void registerWith() {}

  static DesktopTaskOptions _desktopOptions = const DesktopTaskOptions();

  /// The desktop options set with [configure].
  static DesktopTaskOptions get desktopOptions => _desktopOptions;

  /// Keeps [options]; they have no effect on the web.
  static Future<void> configure(DesktopTaskOptions options) async {
    _desktopOptions = options;
  }

  /// Always false on the web.
  static Future<bool> wasLaunchedAtLogin() async => false;
}
