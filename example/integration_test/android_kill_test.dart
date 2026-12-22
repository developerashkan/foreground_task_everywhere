// The case that matters in production: the process is killed while the task
// works. Run in two phases by tool/android_ci_test.sh:
//   KILL_PHASE=a  starts a task that saves a checkpoint each second, then
//                 prints FTE_KILL_ME; the script kills the app with kill -9.
//   KILL_PHASE=b  the next launch: the last stop must be "killed", the
//                 checkpoint must be there to resume from, and a clean stop
//                 must be noted as "stopped".
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

const String phase = String.fromEnvironment('KILL_PHASE');
const String kCheckpoint = 'kill_test_checkpoint';

@pragma('vm:entry-point')
void killTestCallback() => FlutterForegroundTask.setTaskHandler(_Worker());

/// Counts "uploaded chunks" and saves the count as its checkpoint, resuming
/// from the saved count when it starts again.
class _Worker extends TaskHandler {
  int _done = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    _done = await FlutterForegroundTask.getData<int>(key: kCheckpoint) ?? 0;
    FlutterForegroundTask.sendDataToMain('start:${starter.name}');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    _done++;
    FlutterForegroundTask.saveData(key: kCheckpoint, value: _done);
    FlutterForegroundTask.sendDataToMain('chunk:$_done');
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final bool run = Platform.isAndroid && (phase == 'a' || phase == 'b');
  tearDownAll(() => Future<void>.delayed(const Duration(seconds: 6)));

  final StreamController<Object> events = StreamController.broadcast();
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.addTaskDataCallback(events.add);

  void init() => FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'kill',
      channelName: 'kill',
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.repeat(1000),
    ),
  );

  Future<void> chunks(int n) => events.stream
      .where((e) => '$e'.startsWith('chunk:'))
      .take(n)
      .drain<void>()
      .timeout(const Duration(seconds: 30));

  testWidgets(
    'phase a: a task at work, then killed',
    (tester) async {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
      await FlutterForegroundTask.removeData(key: kCheckpoint);
      init();
      final Future<void> working = chunks(3);
      final ServiceRequestResult r = await FlutterForegroundTask.startService(
        notificationTitle: 'Uploading',
        notificationText: 'kill test',
        callback: killTestCallback,
      );
      expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
      await working;
      // ignore: avoid_print
      print('FTE_KILL_ME');
      await Future<void>.delayed(const Duration(seconds: 90));
      fail('The script did not kill the app.');
    },
    skip: !run || phase != 'a',
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'phase b: the kill is known and the work can resume',
    (tester) async {
      final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
      expect(last?.reason, ServiceStopReason.killed, reason: '$last');
      final int? checkpoint = await FlutterForegroundTask.getData<int>(
        key: kCheckpoint,
      );
      expect(
        checkpoint,
        greaterThanOrEqualTo(3),
        reason: 'the work done before the kill was saved',
      );

      // Android may have restarted the service by itself; start clean.
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
      init();
      final Future<Object> started = events.stream
          .firstWhere((e) => '$e'.startsWith('start:'))
          .timeout(const Duration(seconds: 30));
      await FlutterForegroundTask.startService(
        notificationTitle: 'Uploading',
        notificationText: 'resume',
        callback: killTestCallback,
      );
      await started;
      final Future<Object> next = events.stream
          .firstWhere((e) => '$e'.startsWith('chunk:'))
          .timeout(const Duration(seconds: 30));
      final int resumedAt = int.parse('${await next}'.substring(6));
      expect(
        resumedAt,
        greaterThan(checkpoint!),
        reason: 'resumed, not redone',
      );

      await FlutterForegroundTask.stopService();
      ServiceStopInfo? stopped;
      for (int k = 0; k < 50; k++) {
        stopped = await FlutterForegroundTask.getLastStop();
        if (stopped?.reason == ServiceStopReason.stopped) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(stopped?.reason, ServiceStopReason.stopped, reason: '$stopped');
      await FlutterForegroundTask.removeData(key: kCheckpoint);
    },
    skip: !run || phase != 'b',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
