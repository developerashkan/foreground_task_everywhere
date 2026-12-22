// Shared by the Android 15 time-limit tests. Each scenario is its own file,
// because each needs to start the service with the app in the foreground,
// which also gives dataSync a fresh time budget. CI shortens that budget:
//   adb shell device_config put activity_manager data_sync_fgs_timeout_duration 15000
// and passes --dart-define=ANDROID_API=<level>.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';

const int androidApi = int.fromEnvironment('ANDROID_API');
const bool hasTimeLimits = androidApi >= 35;

@pragma('vm:entry-point')
void timeoutCallback() =>
    FlutterForegroundTask.setTaskHandler(TimeoutHandler());

class TimeoutHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async =>
      FlutterForegroundTask.sendDataToMain('start');

  @override
  void onRepeatEvent(DateTime timestamp) =>
      FlutterForegroundTask.sendDataToMain('tick');

  @override
  void onServiceTimeout(ForegroundServiceTypes type) =>
      FlutterForegroundTask.sendDataToMain('timeout:${type.rawValue}');

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async =>
      FlutterForegroundTask.sendDataToMain('destroy:$isTimeout');
}

final StreamController<Object> events = StreamController.broadcast();

void setUpEvents() {
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.addTaskDataCallback(events.add);
}

Future<void> waitFor(String e, [int seconds = 20]) =>
    events.stream.firstWhere((x) => x == e).timeout(Duration(seconds: seconds));

Future<void> startService(List<ForegroundServiceTypes> types) async {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'a15',
      channelName: 'a15',
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.repeat(500),
    ),
  );
  final Future<void> started = waitFor('start');
  final ServiceRequestResult r = await FlutterForegroundTask.startService(
    notificationTitle: 'a15',
    notificationText: 'running',
    serviceTypes: types,
    callback: timeoutCallback,
  );
  expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
  await started;
}
