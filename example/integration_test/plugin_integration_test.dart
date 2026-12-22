// Runs on every platform:
//   flutter test integration_test -d windows   (or an emulator / simulator)
import 'dart:async';
import 'dart:io';

import 'package:foreground_task_everywhere/foreground_task_everywhere_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

@pragma('vm:entry-point')
void itCallback() => FlutterForegroundTask.setTaskHandler(_ItHandler());

class _ItHandler extends TaskHandler {
  int _n = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async =>
      FlutterForegroundTask.sendDataToMain('start');

  @override
  void onRepeatEvent(DateTime timestamp) {
    _n++;
    // Exercises the task -> main -> native update path.
    FlutterForegroundTask.updateService(notificationText: 'tick $_n');
    FlutterForegroundTask.sendDataToMain('tick');
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async =>
      FlutterForegroundTask.sendDataToMain('destroy');

  @override
  void onReceiveData(Object data) =>
      FlutterForegroundTask.sendDataToMain('echo:$data');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // The task's engine runs this file's code in a second isolate. Let it be
  // destroyed before the run ends, so flutter test reads the results from
  // the right isolate (it lost them, or waited forever, otherwise).
  tearDownAll(() async {
    if (Platform.isAndroid) {
      await Future<void>.delayed(const Duration(seconds: 6));
    }
  });

  testWidgets('service runs a task with the real native side', (tester) async {
    final bool desktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    expect(
      FlutterForegroundTaskPlatform.instance,
      desktop
          ? isA<ForegroundTaskDesktop>()
          : isA<MethodChannelFlutterForegroundTask>(),
    );

    final StreamController<Object> events = StreamController.broadcast();
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(events.add);
    Future<void> waitFor(String e) => events.stream
        .firstWhere((x) => x == e)
        .timeout(const Duration(seconds: 15));
    // Hiding and showing a window is asynchronous on every desktop system,
    // so wait up to 5 seconds for the expected state.
    Future<bool> foregroundBecomes(bool expected) async {
      for (int i = 0; i < 50; i++) {
        final bool now = await FlutterForegroundTask.isAppOnForeground;
        if (now == expected) return now;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return FlutterForegroundTask.isAppOnForeground;
    }

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'it',
        channelName: 'it',
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(200),
      ),
    );

    final Future<void> started = waitFor('start');
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'Integration test',
      notificationText: 'starting',
      notificationButtons: const [NotificationButton(id: 'a', text: 'A')],
      callback: itCallback,
    );
    expect(r, isA<ServiceRequestSuccess>());
    await started;
    await waitFor('tick');
    await waitFor('tick');

    final Future<void> echo = waitFor('echo:hello');
    FlutterForegroundTask.sendDataToTask('hello');
    await echo;

    if (desktop) {
      // The window can be hidden and shown again while the task runs. The
      // first check fails if the plugin cannot find the app window at all.
      expect(await FlutterForegroundTask.isAppOnForeground, isTrue);
      FlutterForegroundTask.minimizeApp();
      expect(await foregroundBecomes(false), isFalse);
      await waitFor('tick');
      FlutterForegroundTask.launchApp();
      expect(await foregroundBecomes(true), isTrue);
    }

    if (desktop) {
      // System notification and progress, read back from the native side.
      await ForegroundTaskDesktop.configure(
        const DesktopTaskOptions(showSystemNotification: true),
      );
      await FlutterForegroundTask.updateService(
        notificationTitle: 'Syncing',
        notificationText: 'native',
        notificationProgress: const NotificationProgress(max: 10, progress: 4),
      );
      Map<String, dynamic> state =
          await ForegroundTaskDesktop.debugNativeState();
      expect(state['progress'], 40, reason: '$state');
      expect(state['notifications'], greaterThanOrEqualTo(1), reason: '$state');
      expect(state['lastNotificationTitle'], 'Syncing', reason: '$state');
      // The task sets its own text on each repeat event, so only the first
      // line (title and percentage) is fixed here.
      expect(
        '${state['tooltip']}',
        startsWith('Syncing (40%)\n'),
        reason: '$state',
      );

      await FlutterForegroundTask.updateService(
        notificationProgress: const NotificationProgress.indeterminate(),
      );
      state = await ForegroundTaskDesktop.debugNativeState();
      expect(state['progress'], -2, reason: '$state');

      await FlutterForegroundTask.updateService(
        notificationProgress: const NotificationProgress.none(),
      );
      state = await ForegroundTaskDesktop.debugNativeState();
      expect(state['progress'], -1, reason: '$state');
      await ForegroundTaskDesktop.configure(const DesktopTaskOptions());
    }

    expect(await ForegroundTaskDesktop.wasLaunchedAtLogin(), isFalse);

    final Future<void> destroyed = waitFor('destroy');
    expect(
      await FlutterForegroundTask.stopService(),
      isA<ServiceRequestSuccess>(),
    );
    await destroyed;
    expect(await FlutterForegroundTask.isRunningService, isFalse);
    final ServiceStopInfo? last = await FlutterForegroundTask.getLastStop();
    expect(last?.reason, ServiceStopReason.stopped, reason: '$last');
    if (desktop) {
      final BackgroundCapabilities c =
          await FlutterForegroundTask.getBackgroundCapabilities();
      expect(c.isContinuous, isTrue, reason: '$c');
    }
    await events.close();
  });
}
