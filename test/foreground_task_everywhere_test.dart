import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:foreground_task_everywhere/foreground_task_everywhere_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:foreground_task_everywhere/src/native_bridge.dart';
import 'package:foreground_task_everywhere/src/core/run_journal.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------- task side
// These run in the task isolate. They report back with sendDataToMain.

@pragma('vm:entry-point')
void echoCallback() => FlutterForegroundTask.setTaskHandler(EchoHandler());

@pragma('vm:entry-point')
void onceCallback() => FlutterForegroundTask.setTaskHandler(
  EchoHandler(onRepeat: (h) => FlutterForegroundTask.sendDataToMain('once')),
);

@pragma('vm:entry-point')
void selfUpdateCallback() => FlutterForegroundTask.setTaskHandler(
  EchoHandler(
    onRepeat: (h) => FlutterForegroundTask.updateService(
      notificationTitle: 'tick ${++h.ticks}',
      notificationText: 'from task',
    ),
  ),
);

@pragma('vm:entry-point')
void selfStopCallback() => FlutterForegroundTask.setTaskHandler(
  EchoHandler(onRepeat: (h) => FlutterForegroundTask.stopService()),
);

@pragma('vm:entry-point')
void crashCallback() => FlutterForegroundTask.setTaskHandler(
  EchoHandler(
    onStartHook: (starter) {
      if (starter == TaskStarter.developer) {
        // Kill the isolate as a crash would.
        Timer(const Duration(milliseconds: 50), () => Isolate.exit());
      }
    },
  ),
);

class EchoHandler extends TaskHandler {
  EchoHandler({this.onRepeat, this.onStartHook});

  final void Function(EchoHandler h)? onRepeat;
  final void Function(TaskStarter starter)? onStartHook;
  int ticks = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain('start:${starter.name}');
    onStartHook?.call(starter);
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    if (onRepeat != null) {
      onRepeat!(this);
    } else {
      FlutterForegroundTask.sendDataToMain('repeat');
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    FlutterForegroundTask.sendDataToMain('destroy:$isTimeout');
  }

  @override
  void onReceiveData(Object data) =>
      FlutterForegroundTask.sendDataToMain({'echo': data});

  @override
  void onNotificationButtonPressed(String id) =>
      FlutterForegroundTask.sendDataToMain('button:$id');

  @override
  void onNotificationPressed() =>
      FlutterForegroundTask.sendDataToMain('pressed');
}

// ---------------------------------------------------------------- main side

class FakeBridge implements NativeBridge {
  final List<String> calls = [];
  final List<Map<String, dynamic>> indicatorArgs = [];
  NativeEvents? events;
  bool visible = true;

  @override
  void setEventHandler(NativeEvents events) => this.events = events;

  @override
  Future<void> startIndicator(Map<String, dynamic> args) async {
    calls.add('start');
    indicatorArgs.add(args);
  }

  @override
  Future<void> updateIndicator(Map<String, dynamic> args) async {
    calls.add('update');
    indicatorArgs.add(args);
  }

  @override
  Future<void> stopIndicator() async => calls.add('stop');

  @override
  Future<void> showWindow() async {
    calls.add('show');
    visible = true;
  }

  @override
  Future<void> hideWindow() async {
    calls.add('hide');
    visible = false;
  }

  @override
  Future<bool> isWindowVisible() async => visible;

  @override
  Future<void> quitApp() async => calls.add('quit');

  @override
  Future<Map<String, dynamic>> debugState() async => {};

  @override
  Future<bool> wasLaunchedAtLogin() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBridge bridge;
  late ForegroundTaskDesktop platform;
  late StreamController<Object> received;

  void initService(
    ForegroundTaskEventAction action, {
    bool autoRunOnBoot = false,
  }) {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'test',
        channelName: 'test',
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: action,
        autoRunOnBoot: autoRunOnBoot,
      ),
    );
  }

  Future<Object> next() =>
      received.stream.first.timeout(const Duration(seconds: 10));

  Future<void> waitFor(Object expected) async {
    await received.stream
        .firstWhere((e) => e.toString() == expected.toString())
        .timeout(const Duration(seconds: 10));
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterForegroundTask.resetStatic();
    bridge = FakeBridge();
    platform = ForegroundTaskDesktop(bridge: bridge);
    FlutterForegroundTaskPlatform.instance = platform;
    received = StreamController<Object>.broadcast();
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(received.add);
  });

  tearDown(() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    await received.close();
  });

  test('start runs onStart and repeat events in a task isolate', () async {
    initService(ForegroundTaskEventAction.repeat(30), autoRunOnBoot: true);
    final Future<Object> first = next();
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'Title',
      notificationText: 'Text',
      notificationButtons: const [NotificationButton(id: 'a', text: 'A')],
      callback: echoCallback,
    );
    expect(r, isA<ServiceRequestSuccess>());
    expect(await first, 'start:developer');
    await waitFor('repeat');
    await waitFor('repeat');

    expect(await FlutterForegroundTask.isRunningService, isTrue);
    expect(bridge.calls, ['start']);
    final Map<String, dynamic> args = bridge.indicatorArgs.single;
    expect(args['title'], 'Title');
    expect(args['text'], 'Text');
    expect(args['buttons'], [
      {'id': 'a', 'text': 'A'},
    ]);
    expect(args['keepAwake'], isTrue);
    expect(args['launchAtLogin'], isTrue);
    expect((args['desktop'] as Map)['hideWindowOnClose'], isTrue);
  });

  test('a second start fails while running', () async {
    initService(ForegroundTaskEventAction.nothing());
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    expect(r, isA<ServiceRequestFailure>());
    expect(
      (r as ServiceRequestFailure).error,
      isA<ServiceAlreadyStartedException>(),
    );
  });

  test('data, button and indicator press reach the handler', () async {
    initService(ForegroundTaskEventAction.nothing());
    final Future<Object> started = next();
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    await started;

    final Future<void> echo = waitFor({
      'echo': {
        'n': 1,
        'l': [1, 2],
      },
    });
    FlutterForegroundTask.sendDataToTask({
      'n': 1,
      'l': [1, 2],
    });
    await echo;

    final Future<void> button = waitFor('button:stop');
    bridge.events!.onButtonPressed('stop');
    await button;

    final Future<void> pressed = waitFor('pressed');
    bridge.events!.onIndicatorPressed();
    await pressed;
  });

  test('data sent before the task is ready is not lost', () async {
    initService(ForegroundTaskEventAction.nothing());
    final Future<void> echo = waitFor({'echo': 'early'});
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    FlutterForegroundTask.sendDataToTask('early');
    await echo;
  });

  test('stop waits for onDestroy and removes the indicator', () async {
    initService(ForegroundTaskEventAction.nothing());
    final Future<Object> started = next();
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    await started;

    final Future<void> destroyed = waitFor('destroy:false');
    final ServiceRequestResult r = await FlutterForegroundTask.stopService();
    expect(r, isA<ServiceRequestSuccess>());
    await destroyed;
    expect(bridge.calls, ['start', 'stop']);
    expect(platform.hasTask, isFalse);
    expect(await FlutterForegroundTask.isRunningService, isFalse);
  });

  test('once fires a single repeat event', () async {
    initService(ForegroundTaskEventAction.once());
    final Future<void> once = waitFor('once');
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: onceCallback,
    );
    await once;
  });

  test('updateService from the task updates the indicator', () async {
    initService(ForegroundTaskEventAction.repeat(30));
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: selfUpdateCallback,
    );
    final DateTime until = DateTime.now().add(const Duration(seconds: 10));
    while (!bridge.calls.contains('update') && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(bridge.calls, contains('update'));
    final Map<String, dynamic> args = bridge.indicatorArgs.last;
    expect(args['title'], startsWith('tick '));
    expect(args['text'], 'from task');
  });

  test('stopService from the task stops the service', () async {
    initService(ForegroundTaskEventAction.repeat(30));
    final Future<void> destroyed = waitFor('destroy:false');
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: selfStopCallback,
    );
    await destroyed;
    final DateTime until = DateTime.now().add(const Duration(seconds: 10));
    while (await FlutterForegroundTask.isRunningService &&
        DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await FlutterForegroundTask.isRunningService, isFalse);
    expect(bridge.calls.last, 'stop');
  });

  test('a crashed task is restarted with TaskStarter.system', () async {
    initService(ForegroundTaskEventAction.nothing());
    final Future<void> restarted = waitFor('start:system');
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: crashCallback,
    );
    await restarted;
    expect(platform.hasTask, isTrue);
  });

  test('a crash is noted as killed, a stop as stopped', () async {
    initService(ForegroundTaskEventAction.nothing());
    expect(await FlutterForegroundTask.getLastStop(), isNull);
    final Future<void> restarted = waitFor('start:system');
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: crashCallback,
    );
    await restarted;
    final ServiceStopInfo? crashed = await FlutterForegroundTask.getLastStop();
    expect(crashed?.reason, ServiceStopReason.killed, reason: '$crashed');
    expect(crashed?.startedAt, isNotNull);

    await FlutterForegroundTask.stopService();
    final ServiceStopInfo? stopped = await FlutterForegroundTask.getLastStop();
    expect(stopped?.reason, ServiceStopReason.stopped, reason: '$stopped');
  });

  test('a run left noted while no service runs was killed', () async {
    final int t = DateTime(2026, 1, 2, 3, 4).millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'foreground_task_everywhere.journal.run':
          '{"startedAt": ${t - 60000}, "aliveAt": $t}',
    });
    final ServiceStopInfo? info = await FlutterForegroundTask.getLastStop();
    expect(info?.reason, ServiceStopReason.killed);
    expect(
      info?.time,
      DateTime.fromMillisecondsSinceEpoch(t),
      reason: 'the last time it was seen alive',
    );
    expect(info?.startedAt, DateTime.fromMillisecondsSinceEpoch(t - 60000));
  });

  test('onDestroy arguments: old bool and the map with a reason', () {
    expect(RunJournal.parseDestroy(null), (false, ServiceStopReason.stopped));
    expect(RunJournal.parseDestroy(true), (true, ServiceStopReason.timeout));
    expect(
      RunJournal.parseDestroy({'isTimeout': false, 'reason': 'appTerminated'}),
      (false, ServiceStopReason.appTerminated),
    );
    expect(RunJournal.parseDestroy({'isTimeout': true}), (
      true,
      ServiceStopReason.timeout,
    ));
  });

  test('desktop: background work is continuous', () async {
    final BackgroundCapabilities c =
        await FlutterForegroundTask.getBackgroundCapabilities();
    expect(c.mode, BackgroundMode.continuous);
    expect(c.limits, isEmpty);
    expect(c.isContinuous, isTrue);
  });

  test('updateService changes the event action of a running task', () async {
    initService(ForegroundTaskEventAction.nothing());
    final Future<Object> started = next();
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    await started;
    final Future<void> repeat = waitFor('repeat');
    await FlutterForegroundTask.updateService(
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(30),
      ),
      notificationText: 'new text',
    );
    await repeat;
    expect(bridge.indicatorArgs.last['text'], 'new text');
  });

  test('without a callback only the indicator runs', () async {
    initService(ForegroundTaskEventAction.nothing());
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
    );
    expect(platform.hasTask, isFalse);
    expect(await FlutterForegroundTask.isRunningService, isTrue);
  });

  test('quit from the menu stops the service, then quits', () async {
    initService(ForegroundTaskEventAction.nothing());
    final Future<Object> started = next();
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      callback: echoCallback,
    );
    await started;
    final Future<void> destroyed = waitFor('destroy:false');
    bridge.events!.onQuitRequested();
    await destroyed;
    final DateTime until = DateTime.now().add(const Duration(seconds: 10));
    while (!bridge.calls.contains('quit') && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(bridge.calls, ['start', 'stop', 'quit']);
  });

  test('minimizeApp and launchApp hide and show the window', () async {
    FlutterForegroundTask.minimizeApp();
    await Future<void>.delayed(Duration.zero);
    expect(await FlutterForegroundTask.isAppOnForeground, isFalse);
    FlutterForegroundTask.launchApp();
    await Future<void>.delayed(Duration.zero);
    expect(await FlutterForegroundTask.isAppOnForeground, isTrue);
    expect(bridge.calls, ['hide', 'show']);
  });

  test('desktop has no Android permission gates', () async {
    expect(
      await FlutterForegroundTask.checkNotificationPermission(),
      NotificationPermission.granted,
    );
    expect(await FlutterForegroundTask.isIgnoringBatteryOptimizations, isTrue);
    expect(await FlutterForegroundTask.canScheduleExactAlarms, isTrue);
  });

  test('configure is reflected in the indicator arguments', () async {
    await ForegroundTaskDesktop.configure(
      const DesktopTaskOptions(quitMenuLabel: 'Exit', hideWindowOnClose: false),
    );
    addTearDown(
      () => ForegroundTaskDesktop.configure(const DesktopTaskOptions()),
    );
    initService(ForegroundTaskEventAction.nothing());
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
    );
    final Map desktop = bridge.indicatorArgs.single['desktop'] as Map;
    expect(desktop['quitMenuLabel'], 'Exit');
    expect(desktop['hideWindowOnClose'], isFalse);
  });

  test('progress reaches the native side, and none() removes it', () async {
    initService(ForegroundTaskEventAction.nothing());
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 't',
      notificationProgress: const NotificationProgress(max: 10, progress: 4),
    );
    expect(bridge.indicatorArgs.last['progress'], {
      'max': 10,
      'progress': 4,
      'indeterminate': false,
    });

    await FlutterForegroundTask.updateService(notificationText: 'x');
    expect(bridge.indicatorArgs.last['progress'], {
      'max': 10,
      'progress': 4,
      'indeterminate': false,
    }, reason: 'an update without progress keeps it');

    await FlutterForegroundTask.updateService(
      notificationProgress: const NotificationProgress.indeterminate(),
    );
    expect(
      (bridge.indicatorArgs.last['progress'] as Map)['indeterminate'],
      isTrue,
    );

    await FlutterForegroundTask.updateService(
      notificationProgress: const NotificationProgress.none(),
    );
    expect(bridge.indicatorArgs.last['progress'], isNull);
  });

  test('system notification: on start and when the text changes, only when '
      'turned on', () async {
    initService(ForegroundTaskEventAction.nothing());
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 'a',
    );
    expect(bridge.indicatorArgs.last['postNotification'], isFalse);
    await FlutterForegroundTask.stopService();

    await ForegroundTaskDesktop.configure(
      const DesktopTaskOptions(showSystemNotification: true),
    );
    addTearDown(
      () => ForegroundTaskDesktop.configure(const DesktopTaskOptions()),
    );
    await FlutterForegroundTask.startService(
      notificationTitle: 't',
      notificationText: 'a',
    );
    expect(bridge.indicatorArgs.last['postNotification'], isTrue);

    await FlutterForegroundTask.updateService(
      notificationProgress: const NotificationProgress(max: 2, progress: 1),
    );
    expect(
      bridge.indicatorArgs.last['postNotification'],
      isFalse,
      reason: 'progress alone does not post again',
    );

    await FlutterForegroundTask.updateService(notificationText: 'b');
    expect(bridge.indicatorArgs.last['postNotification'], isTrue);
  });

  test('sendDataToMain tells whether anyone listens (PR #403)', () async {
    // Nobody needs the data itself; received is closed in tearDown.
    FlutterForegroundTask.removeTaskDataCallback(received.add);
    expect(FlutterForegroundTask.sendDataToMain('x'), isTrue);
    // What a closed UI leaves: no port under the name.
    IsolateNameServer.removePortNameMapping(
      'foreground_task_everywhere/isolateComPort',
    );
    expect(FlutterForegroundTask.sendDataToMain('y'), isFalse);
    FlutterForegroundTask.initCommunicationPort();
    expect(FlutterForegroundTask.sendDataToMain('z'), isTrue);
  });
}
