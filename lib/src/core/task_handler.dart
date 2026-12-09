import 'flutter_foreground_task.dart';

/// A class that implements a task handler.
abstract class TaskHandler {
  /// Called when the task is started.
  Future<void> onStart(DateTime timestamp, TaskStarter starter);

  /// Called based on the eventAction set in [ForegroundTaskOptions].
  ///
  /// - .nothing() : Not use onRepeatEvent callback.
  /// - .once() : Call onRepeatEvent only once.
  /// - .repeat(interval) : Call onRepeatEvent at milliseconds interval.
  void onRepeatEvent(DateTime timestamp);

  /// Called when the task is destroyed.
  Future<void> onDestroy(DateTime timestamp, bool isTimeout);

  /// Called when data is sent using [FlutterForegroundTask.sendDataToTask].
  void onReceiveData(Object data) {}

  /// Called when the notification button is pressed.
  void onNotificationButtonPressed(String id) {}

  /// Called when the notification itself is pressed.
  void onNotificationPressed() {}

  /// Called when the notification itself is dismissed.
  ///
  /// - AOS: only work Android 14+
  ///
  /// - iOS: only work iOS 12+
  void onNotificationDismissed() {}

  /// Called when Android ends the time a service type may run in the
  /// foreground (Android 15+: `dataSync` and `mediaProcessing` may run 6
  /// hours in 24, and the counter restarts when the app comes to the front).
  ///
  /// If the service was started with other types too (for example
  /// `dataSync` and `connectedDevice`), it keeps running with those and this
  /// is the only call. Otherwise the service stops next and [onDestroy] is
  /// called with `isTimeout: true`.
  ///
  /// - AOS: only work Android 15+
  void onServiceTimeout(ForegroundServiceTypes type) {}

  /// Called when iOS ends the continued processing started with
  /// [FlutterForegroundTask.startIOSContinuedProcessing] before the work was
  /// finished. The app goes back to normal background rules right after: save
  /// what is needed now.
  ///
  /// - iOS: only iOS 26+
  void onIOSContinuedProcessingExpired() {}
}

/// The starter that started the task.
enum TaskStarter {
  /// The task has been started by the developer.
  developer,

  /// The task has been started by the system.
  system;

  static TaskStarter fromIndex(int index) => TaskStarter.values[index];
}
