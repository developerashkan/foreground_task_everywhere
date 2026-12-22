// iOS checks for the fixes of phase 3.
//   flutter test integration_test/ios_phase3_test.dart -d <simulator>
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

@pragma('vm:entry-point')
void phase3Callback() => FlutterForegroundTask.setTaskHandler(_Phase3Handler());

class _Phase3Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain('start:${starter.name}');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain('repeat');
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    // Async work: flutter_foreground_task's sleep(5) never let this finish.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    FlutterForegroundTask.sendDataToMain('destroy:done');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final bool ios = Platform.isIOS;

  final StreamController<Object> events = StreamController.broadcast();
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.addTaskDataCallback(events.add);

  Future<Object> next(Object value, [int seconds = 20]) => events.stream
      .firstWhere((e) => e == value)
      .timeout(Duration(seconds: seconds));

  Future<void> start() async {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'p3',
        channelName: 'p3',
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
      ),
    );
    final Future<Object> started = next('start:developer');
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'p3',
      notificationText: 'phase 3',
      callback: phase3Callback,
    );
    expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
    await started;
  }

  tearDown(() async {
    await FlutterForegroundTask.setIOSBackgroundRefreshEnabled(true);
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  });

  testWidgets(
    'background refresh runs onRepeatEvent (#374)',
    (tester) async {
      await start();
      final Future<Object> repeat = next('repeat');
      expect(await FlutterForegroundTask.debugSimulateIOSAppRefresh(), isTrue);
      await repeat;
    },
    skip: !ios,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'background refresh starts the task again after iOS ended the '
    'app (#374)',
    (tester) async {
      await start();
      final Future<Object> restarted = next('start:system');
      final Future<Object> repeat = next('repeat');
      expect(
        await FlutterForegroundTask.debugSimulateIOSAppRefresh(
          afterProcessEnd: true,
        ),
        isTrue,
      );
      await restarted;
      await repeat;
      expect(await FlutterForegroundTask.isRunningService, isTrue);
      // The run iOS ended never got onDestroy: it is known as killed.
      final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
      expect(last?.reason, ServiceStopReason.killed, reason: '$last');
    },
    skip: !ios,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'background refresh can be turned off (PR #402)',
    (tester) async {
      await start();
      final BackgroundCapabilities on =
          await FlutterForegroundTask.getBackgroundCapabilities();
      expect(
        on.mode == BackgroundMode.periodic ||
            on.limits.contains(BackgroundLimit.backgroundRefreshOff),
        isTrue,
        reason: '$on',
      );
      await FlutterForegroundTask.setIOSBackgroundRefreshEnabled(false);
      expect(
        await FlutterForegroundTask.isIOSBackgroundRefreshEnabled,
        isFalse,
      );
      final BackgroundCapabilities off =
          await FlutterForegroundTask.getBackgroundCapabilities();
      expect(off.mode, BackgroundMode.none, reason: '$off');
      expect(off.limits, contains(BackgroundLimit.backgroundRefreshOff));
      bool repeated = false;
      final StreamSubscription<Object> sub = events.stream.listen((e) {
        if (e == 'repeat') repeated = true;
      });
      await FlutterForegroundTask.debugSimulateIOSAppRefresh();
      await Future<void>.delayed(const Duration(seconds: 2));
      await sub.cancel();
      expect(repeated, isFalse);
      await FlutterForegroundTask.setIOSBackgroundRefreshEnabled(true);
      expect(await FlutterForegroundTask.isIOSBackgroundRefreshEnabled, isTrue);
    },
    skip: !ios,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'async onDestroy finishes when the app is ended, within the '
    'time iOS allows (#392, #399)',
    (tester) async {
      await start();
      final Future<Object> destroyed = next('destroy:done', 10);
      final Stopwatch watch = Stopwatch()..start();
      await FlutterForegroundTask.debugSimulateIOSTerminate();
      watch.stop();
      await destroyed;
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 3600)));
      expect(await FlutterForegroundTask.isRunningService, isFalse);
      final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
      expect(last?.reason, ServiceStopReason.appTerminated, reason: '$last');
    },
    skip: !ios,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'continued processing reports why it cannot start, or starts '
    '(#381)',
    (tester) async {
      await start();
      final String state =
          await FlutterForegroundTask.iOSContinuedProcessingState;
      final String? error =
          await FlutterForegroundTask.startIOSContinuedProcessing(
            title: 'Exporting',
            subtitle: 'phase 3 test',
          );
      if (state == 'unsupported') {
        expect(error, isNotNull);
      } else {
        // The simulator may refuse it, but must say why, and never crash.
        final String after =
            await FlutterForegroundTask.iOSContinuedProcessingState;
        expect(
          error == null ? after : 'refused',
          isIn(['pending', 'running', 'refused']),
        );
        await FlutterForegroundTask.updateIOSContinuedProcessing(progress: 0.5);
        await FlutterForegroundTask.stopIOSContinuedProcessing();
      }
    },
    skip: !ios,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
