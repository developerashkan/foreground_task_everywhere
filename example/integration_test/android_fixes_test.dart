// Android checks for the bugs fixed from flutter_foreground_task 11.0.3.
//   flutter test integration_test/android_fixes_test.dart -d <emulator>
// The example's manifest declares the service types dataSync and camera,
// and never asks for the CAMERA permission.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere_platform_interface.dart';
import 'package:integration_test/integration_test.dart';

@pragma('vm:entry-point')
void tickCallback() => FlutterForegroundTask.setTaskHandler(_TickHandler());

class _TickHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async =>
      FlutterForegroundTask.sendDataToMain('start');

  @override
  void onRepeatEvent(DateTime timestamp) =>
      FlutterForegroundTask.sendDataToMain('tick');

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async =>
      FlutterForegroundTask.sendDataToMain('destroy');
}

/// A task whose onDestroy never finishes.
@pragma('vm:entry-point')
void stuckCallback() => FlutterForegroundTask.setTaskHandler(_StuckHandler());

class _StuckHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async =>
      FlutterForegroundTask.sendDataToMain('start');

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) =>
      Completer<void>().future;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // The task's engine runs this file's code in a second isolate. Let it be
  // destroyed before the run ends, so flutter test reads the results from
  // the right isolate (it lost them, or waited forever, otherwise).
  tearDownAll(() => Future<void>.delayed(const Duration(seconds: 6)));
  final bool android = Platform.isAndroid;

  final StreamController<Object> events = StreamController.broadcast();
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.addTaskDataCallback(events.add);
  Future<void> waitFor(String e, [int seconds = 20]) => events.stream
      .firstWhere((x) => x == e)
      .timeout(Duration(seconds: seconds));

  void init({bool? stopWithTask}) => FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'fixes',
      channelName: 'fixes',
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.repeat(300),
      stopWithTask: stopWithTask,
    ),
  );

  void step(String s) => debugPrint('STEP $s');

  Future<void> start(
    Function callback, {
    List<ForegroundServiceTypes>? types,
  }) async {
    step('start');
    final Future<void> started = waitFor('start');
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'fixes',
      notificationText: 'running',
      serviceTypes: types,
      callback: callback,
    );
    expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
    step('startService returned');
    await started;
    step('task started');
  }

  Future<void> stopped() async {
    for (
      int k = 0;
      k < 100 && await FlutterForegroundTask.isRunningService;
      k++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> stop() async {
    step('stop');
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    await stopped();
  }

  tearDown(stop);

  testWidgets(
    'starts without a type whose permission is missing (#320, #354)',
    (tester) async {
      init();
      // dataSync + camera, without the CAMERA permission: used to throw a
      // SecurityException and crash with DidNotStartInTime on Android 14+.
      await start(
        tickCallback,
        types: [ForegroundServiceTypes.dataSync, ForegroundServiceTypes.camera],
      );
      await waitFor('tick');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'reports components left over from flutter_foreground_task (#360)',
    (tester) async {
      const MethodChannel channel = MethodChannel(
        'foreground_task_everywhere/methods',
      );
      final List<Object?> problems =
          await channel.invokeMethod<List<Object?>>('debugManifestProblems') ??
          const [];
      // The debug manifest declares one old receiver; this package's own
      // service is declared, so that is the only problem.
      expect(problems, hasLength(1), reason: '$problems');
      expect(
        '${problems.single}',
        contains('com.pravera.flutter_foreground_task.service.RestartReceiver'),
      );
      // Starting still works: the old entry is only reported.
      init();
      await start(tickCallback);
      await waitFor('tick');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'every platform call answers (#401)',
    (tester) async {
      init();
      await start(tickCallback);
      const MethodChannel channel = MethodChannel(
        'foreground_task_everywhere/methods',
      );
      const Duration t = Duration(seconds: 5);
      await channel.invokeMethod<void>('sendData', 'x').timeout(t);
      await channel.invokeMethod<void>('wakeUpScreen').timeout(t);
      await channel
          .invokeMethod<void>('setOnLockScreenVisibility', false)
          .timeout(t);
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'a restart overtaken by a stop does not crash (#316, #382)',
    (tester) async {
      init();
      for (int i = 0; i < 3; i++) {
        await start(tickCallback);
        final FlutterForegroundTaskPlatform platform =
            FlutterForegroundTaskPlatform.instance;
        // Both commands reach the service before it handles the first one.
        step('restart+stop $i');
        unawaited(platform.restartService());
        await platform.stopService();
        step('stopService returned $i');
        await stopped();
        step('stopped $i');
      }
      // Android crashes the app about 10 s after a start that never reached
      // startForeground(); still being here after that means it did not.
      await Future<void>.delayed(const Duration(seconds: 12));
      expect(await FlutterForegroundTask.isRunningService, isFalse);
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'a task whose onDestroy hangs can be stopped and started again (#373)',
    (tester) async {
      init();
      await start(stuckCallback);
      await stop();
      await start(tickCallback);
      await waitFor('tick');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // Last: it sends the app to the background.
  testWidgets(
    'stopWithTask keeps the service while the app is only in the '
    'background (#404)',
    (tester) async {
      init(stopWithTask: true);
      await start(tickCallback);
      FlutterForegroundTask.minimizeApp();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(await FlutterForegroundTask.isRunningService, isTrue);
      await waitFor('tick');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
