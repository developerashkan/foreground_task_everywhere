// Android checks for the notification fixes of phase 4.
//   flutter test integration_test/android_phase4_test.dart -d <emulator>
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

@pragma('vm:entry-point')
void phase4Callback() => FlutterForegroundTask.setTaskHandler(_Phase4Handler());

class _Phase4Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain('start');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain('tick');
  }

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain('button:$id');
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // See android_phase2_test.dart: let the task engine go before the run ends.
  tearDownAll(() => Future<void>.delayed(const Duration(seconds: 6)));
  final bool android = Platform.isAndroid;

  final StreamController<Object> events = StreamController.broadcast();
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.addTaskDataCallback(events.add);

  Future<Object> next(Object value, [int seconds = 20]) => events.stream
      .firstWhere((e) => e == value)
      .timeout(Duration(seconds: seconds));

  Future<void> start({
    String channelId = 'p4',
    bool playSound = false,
    List<NotificationButton>? buttons,
    NotificationProgress? progress,
    ForegroundTaskEventAction? eventAction,
  }) async {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: channelId,
        channelName: channelId,
        playSound: playSound,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: eventAction ?? ForegroundTaskEventAction.nothing(),
      ),
    );
    final Future<Object> started = next('start');
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'p4',
      notificationText: 'phase 4',
      notificationButtons: buttons,
      notificationProgress: progress,
      callback: phase4Callback,
    );
    expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
    await started;
  }

  tearDown(() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    for (
      int k = 0;
      k < 100 && await FlutterForegroundTask.isRunningService;
      k++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  });

  testWidgets(
    'notification buttons reach onNotificationButtonPressed, also '
    'after the buttons change (#322, #313)',
    (tester) async {
      await start(
        buttons: const [
          NotificationButton(id: 'a', text: 'A'),
          NotificationButton(id: 'b', text: 'B'),
        ],
      );
      Future<Object> pressed = next('button:b');
      expect(
        await FlutterForegroundTask.debugPressAndroidNotificationButton('b'),
        isTrue,
      );
      await pressed;

      // The same position now holds another button: its id must be the new one.
      await FlutterForegroundTask.updateService(
        notificationButtons: const [
          NotificationButton(id: 'c', text: 'C'),
          NotificationButton(id: 'd', text: 'D'),
        ],
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      pressed = next('button:d');
      expect(
        await FlutterForegroundTask.debugPressAndroidNotificationButton('d'),
        isTrue,
      );
      await pressed;
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'playSound gives the channel a sound (#329)',
    (tester) async {
      // A new channel id: Android keeps a channel's settings once created.
      final String channel = 'p4sound${DateTime.now().millisecondsSinceEpoch}';
      await start(channelId: channel, playSound: true);
      final Map<String, dynamic> info =
          await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(
        info['channelImportance'],
        greaterThanOrEqualTo(3),
        reason: '$info',
      );
      expect(info['channelSound'], isTrue, reason: '$info');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'progress in the notification (PR #394)',
    (tester) async {
      await start(progress: const NotificationProgress(max: 100, progress: 10));
      Map<String, dynamic> info =
          await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(info['progressMax'], 100, reason: '$info');
      expect(info['progress'], 10, reason: '$info');

      await FlutterForegroundTask.updateService(
        notificationProgress: const NotificationProgress(
          max: 100,
          progress: 70,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      info = await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(info['progress'], 70, reason: '$info');

      await FlutterForegroundTask.updateService(
        notificationProgress: const NotificationProgress.indeterminate(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      info = await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(info['indeterminate'], isTrue, reason: '$info');

      await FlutterForegroundTask.updateService(
        notificationProgress: const NotificationProgress.none(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      info = await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(info['progressMax'], 0, reason: '$info');
      expect(info['indeterminate'], isFalse, reason: '$info');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'the notification can be hidden and shown while the service '
    'runs (#306)',
    (tester) async {
      await start(eventAction: ForegroundTaskEventAction.repeat(300));
      expect(await FlutterForegroundTask.isAndroidNotificationVisible, isTrue);

      expect(
        await FlutterForegroundTask.setAndroidNotificationVisible(false),
        isTrue,
      );
      expect(await FlutterForegroundTask.isAndroidNotificationVisible, isFalse);
      expect(await FlutterForegroundTask.isRunningService, isTrue);
      await next('tick'); // the task still runs

      // An update while hidden must not bring the notification back.
      await FlutterForegroundTask.updateService(notificationText: 'hidden');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await FlutterForegroundTask.isAndroidNotificationVisible, isFalse);
      await next('tick');

      expect(
        await FlutterForegroundTask.setAndroidNotificationVisible(true),
        isTrue,
      );
      expect(await FlutterForegroundTask.isAndroidNotificationVisible, isTrue);
      await next('tick');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
