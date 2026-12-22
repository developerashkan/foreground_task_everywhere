// Android checks for phase 5: launchApp from the background (#301) and the
// Android 16 progress style.
//   flutter test integration_test/android_phase5_test.dart -d <emulator> --dart-define=ANDROID_API=<api>
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

const int androidApi = int.fromEnvironment('ANDROID_API');

@pragma('vm:entry-point')
void phase5Callback() => FlutterForegroundTask.setTaskHandler(_Phase5Handler());

class _Phase5Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain('start');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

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

  Future<void> start({NotificationProgress? progress}) async {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'p5',
        channelName: 'p5',
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
      ),
    );
    final Future<Object> started = events.stream
        .firstWhere((e) => e == 'start')
        .timeout(const Duration(seconds: 20));
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'p5',
      notificationText: 'phase 5',
      notificationProgress: progress,
      callback: phase5Callback,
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
    'Android 16 shows progress with ProgressStyle',
    (tester) async {
      await start(progress: const NotificationProgress(max: 100, progress: 30));
      final Map<String, dynamic> info =
          await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect('${info['style']}', contains('ProgressStyle'), reason: '$info');
      expect(info['progressMax'], 100, reason: '$info');
    },
    skip: !android || androidApi < 36,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'launchApp in the foreground opens the app',
    (tester) async {
      await start();
      expect(await FlutterForegroundTask.launchApp(), isTrue);
      final Map<String, dynamic> info =
          await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(info['launchUsedNotification'], isFalse, reason: '$info');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // Last: it leaves the app in the background.
  testWidgets(
    'launchApp from the background shows a "tap to open" '
    'notification instead of doing nothing (#301)',
    (tester) async {
      await start();
      FlutterForegroundTask.minimizeApp();
      bool background = false;
      for (int k = 0; k < 50 && !background; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        background = !await FlutterForegroundTask.isAppOnForeground;
      }
      expect(background, isTrue);
      final bool opened = await FlutterForegroundTask.launchApp();
      final Map<String, dynamic> info =
          await FlutterForegroundTask.debugAndroidNotificationInfo();
      expect(opened, isFalse, reason: '$info');
      expect(info['launchUsedNotification'], isTrue, reason: '$info');
    },
    skip: !android || androidApi < 29,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets('capabilities: continuous, with the limits this device has', (
    tester,
  ) async {
    final BackgroundCapabilities c =
        await FlutterForegroundTask.getBackgroundCapabilities();
    expect(c.mode, BackgroundMode.continuous, reason: '$c');
    expect(
      c.limits.contains(BackgroundLimit.batteryOptimized),
      !await FlutterForegroundTask.isIgnoringBatteryOptimizations,
    );
    // The emulator is no Xiaomi or Huawei.
    expect(c.limits, isNot(contains(BackgroundLimit.manufacturerMayStop)));
  }, skip: !android);
}
