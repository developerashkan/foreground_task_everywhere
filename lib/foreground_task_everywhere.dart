/// Foreground tasks on Android, iOS, Windows, macOS and Linux.
///
/// The API is the one of `flutter_foreground_task` (whose Android and iOS
/// code this package started from, see LICENSE), so code written for it
/// works unchanged. Desktop-only settings go through
/// [ForegroundTaskDesktop.configure].
library;

export 'src/core/flutter_foreground_task.dart';

export 'src/desktop_task_options.dart';
// The desktop implementation runs the task in an isolate; web builds get a
// stand-in without `dart:isolate`.
export 'src/foreground_task_everywhere_platform.dart'
    if (dart.library.js_interop) 'src/desktop_web.dart'
    show ForegroundTaskDesktop;
