import 'core/flutter_foreground_task.dart';

// Messages between the main isolate and the task isolate. Each message is a
// map {kType: <one of the names below>, kValue: <payload>}.
const String kType = 't';
const String kValue = 'v';

// task -> main
const String kPort = 'port';
const String kDestroyed = 'destroyed';
const String kUpdate = 'update';
const String kStop = 'stop';
const String kRestart = 'restart';
const String kLaunch = 'launch';
const String kMinimize = 'minimize';

// main -> task (kData goes both ways: from the task it means sendDataToTask)
const String kData = 'data';
const String kButton = 'button';
const String kPressed = 'pressed';
const String kAction = 'action';
const String kDestroy = 'destroy';

/// Packs the arguments of `updateService` into a sendable map.
Map<String, Object?> encodeUpdate({
  ForegroundTaskOptions? options,
  String? title,
  String? text,
  List<NotificationButton>? buttons,
  Function? callback,
  NotificationProgress? progress,
}) => {
  'action': options?.eventAction.toJson(),
  'allowWakeLock': options?.allowWakeLock,
  'autoRunOnBoot': options?.autoRunOnBoot,
  'allowAutoRestart': options?.allowAutoRestart,
  'title': title,
  'text': text,
  'buttons': buttons?.map((b) => {'id': b.id, 'text': b.text}).toList(),
  'callback': callback,
  'progress': progress?.toJson(),
};
