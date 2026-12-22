// Runs in a real browser: flutter test --platform chrome test/web_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere_platform_interface.dart';
import 'package:foreground_task_everywhere/src/web/foreground_task_web.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_web/shared_preferences_web.dart';
import 'package:web/web.dart' as web;

class _Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain('start:${starter.name}');
  }

  @override
  void onRepeatEvent(DateTime timestamp) =>
      FlutterForegroundTask.sendDataToMain('repeat');

  @override
  void onReceiveData(Object data) =>
      FlutterForegroundTask.sendDataToMain('echo:$data');

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    FlutterForegroundTask.sendDataToMain('destroy');
  }
}

void webCallback() => FlutterForegroundTask.setTaskHandler(_Handler());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ForegroundTaskWeb platform;
  late StreamController<Object> events;

  Future<void> waitFor(String e) => events.stream
      .firstWhere((x) => '$x' == e)
      .timeout(
        const Duration(seconds: 10),
        onTimeout: () => fail('no "$e"; log: ${platform.debugLog}'),
      );

  void init(ForegroundTaskEventAction action) => FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'w',
      channelName: 'w',
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(eventAction: action),
  );

  setUp(() async {
    web.window.localStorage.clear();
    // Tests do not run the web plugin registrant: use the real web store
    // (localStorage), as an app does.
    SharedPreferencesPlugin.registerWith(null);
    SharedPreferences.resetStatic();
    FlutterForegroundTask.resetStatic();
    platform = ForegroundTaskWeb();
    FlutterForegroundTaskPlatform.instance = platform;
    events = StreamController<Object>.broadcast();
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(events.add);
  });

  tearDown(() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    FlutterForegroundTask.removeTaskDataCallback(events.add);
    await events.close();
  });

  test('the task runs in the page: start, repeat from the worker, data, '
      'stop', () async {
    init(ForegroundTaskEventAction.repeat(50));
    final Future<void> started = waitFor('start:developer');
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'Sync',
      notificationText: 'web',
      notificationProgress: const NotificationProgress(max: 4, progress: 1),
      callback: webCallback,
    );
    expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
    await started;
    await waitFor('repeat');
    await waitFor('repeat');
    expect(platform.debugHoldsLock, isTrue);
    // ignore: avoid_print
    print(
      'repeat events came from: ${platform.debugTickSource} '
      '${platform.debugLog}',
    );
    expect(platform.debugNotificationTitle, 'Sync (25%)');

    final Future<void> echo = waitFor('echo:{a: 1}');
    FlutterForegroundTask.sendDataToTask({'a': 1});
    await echo;

    final Future<void> destroyed = waitFor('destroy');
    await FlutterForegroundTask.stopService();
    await destroyed;
    expect(platform.debugHoldsLock, isFalse);
    expect(
      (await FlutterForegroundTask.getLastStop())?.reason,
      ServiceStopReason.stopped,
    );
  });

  test(
    'closing the tab is noted as appTerminated and runs onDestroy',
    () async {
      init(ForegroundTaskEventAction.nothing());
      final Future<void> started = waitFor('start:developer');
      await FlutterForegroundTask.startService(
        notificationTitle: 't',
        notificationText: 't',
        callback: webCallback,
      );
      await started;
      final Future<void> destroyed = waitFor('destroy');
      platform.debugSimulateTabClose();
      await destroyed;
      // A new page load: the service is not running.
      platform = ForegroundTaskWeb();
      FlutterForegroundTaskPlatform.instance = platform;
      final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
      expect(last?.reason, ServiceStopReason.appTerminated, reason: '$last');
      expect(last?.startedAt, isNotNull);
    },
  );

  test('a page that went away without pagehide (crash, killed browser) is '
      'noted as killed', () async {
    init(ForegroundTaskEventAction.nothing());
    final Future<void> started = waitFor('start:developer');
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: webCallback,
    );
    await started;
    platform = ForegroundTaskWeb();
    FlutterForegroundTaskPlatform.instance = platform;
    final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
    expect(last?.reason, ServiceStopReason.killed, reason: '$last');
  });

  test('capabilities: only while the page is open', () async {
    final BackgroundCapabilities c =
        await FlutterForegroundTask.getBackgroundCapabilities();
    expect(c.mode, BackgroundMode.none);
    expect(c.isContinuous, isFalse);
  });

  test('sendDataToMain without a listener returns false', () async {
    FlutterForegroundTask.removeTaskDataCallback(events.add);
    expect(FlutterForegroundTask.sendDataToMain('x'), isFalse);
    FlutterForegroundTask.addTaskDataCallback(events.add);
    expect(FlutterForegroundTask.sendDataToMain('x'), isTrue);
  });

  test('notification permission can be read', () async {
    expect(
      await FlutterForegroundTask.checkNotificationPermission(),
      isA<NotificationPermission>(),
    );
  });
}
