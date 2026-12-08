/// `flutter_foreground_task` on every platform it can run on: Android and
/// iOS through `flutter_foreground_task` itself, Windows, macOS and Linux
/// through this package.
///
/// This library re-exports the whole `flutter_foreground_task` API, so one
/// import is enough. Desktop-only settings go through
/// [ForegroundTaskDesktop.configure].
library;

export 'package:flutter_foreground_task/flutter_foreground_task.dart';

export 'src/desktop_task_options.dart';
export 'src/foreground_task_everywhere_platform.dart' show ForegroundTaskDesktop;
