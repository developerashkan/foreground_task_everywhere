/// Windows and macOS support for `flutter_foreground_task`.
///
/// Add this package next to `flutter_foreground_task` and keep using the
/// `FlutterForegroundTask` API. Desktop-only settings go through
/// [ForegroundTaskDesktop.configure].
library;

export 'src/desktop_task_options.dart';
export 'src/foreground_task_desktop_platform.dart' show ForegroundTaskDesktop;
