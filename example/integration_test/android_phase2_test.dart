// Android checks for the "always connected" fixes of phase 2.
//   flutter test integration_test/android_phase2_test.dart -d <emulator>
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

const String integrationTestPlugin =
    'dev.flutter.plugins.integration_test.IntegrationTestPlugin';

/// Tells the test whether the integration_test plugin is registered in the
/// service's engine, and whether this package's own plugin still works there.
@pragma('vm:entry-point')
void probeCallback() => FlutterForegroundTask.setTaskHandler(_ProbeHandler());

class _ProbeHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    try {
      // Answers with an error when registered (there is no activity here).
      await const MethodChannel(
        'plugins.flutter.io/integration_test',
      ).invokeMethod<void>('revertFlutterImage');
      FlutterForegroundTask.sendDataToMain('probe:registered');
    } on MissingPluginException {
      FlutterForegroundTask.sendDataToMain('probe:missing');
    } on PlatformException {
      FlutterForegroundTask.sendDataToMain('probe:registered');
    }
    final ServiceRequestResult r = await FlutterForegroundTask.updateService(
      notificationText: 'probed',
    );
    FlutterForegroundTask.sendDataToMain('own:${r is ServiceRequestSuccess}');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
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

  Future<Object> next(bool Function(Object) test, [int seconds = 20]) =>
      events.stream.firstWhere(test).timeout(Duration(seconds: seconds));

  ForegroundTaskOptions options({List<String> excluded = const []}) =>
      ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        androidExcludedPlugins: excluded,
      );

  void init({List<String> excluded = const []}) => FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'p2',
      channelName: 'p2',
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: options(excluded: excluded),
  );

  Future<void> stopped() async {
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
  }

  tearDown(stopped);

  Future<(Object, Object)> probe({List<String> excluded = const []}) async {
    init(excluded: excluded);
    final Future<Object> plugin = next((e) => '$e'.startsWith('probe:'));
    final Future<Object> own = next((e) => '$e'.startsWith('own:'));
    final ServiceRequestResult r = await FlutterForegroundTask.startService(
      notificationTitle: 'p2',
      notificationText: 'probe',
      callback: probeCallback,
    );
    expect(r, isA<ServiceRequestSuccess>(), reason: '$r');
    return (await plugin, await own);
  }

  testWidgets(
    'every plugin is registered in the service engine by default',
    (tester) async {
      final (Object plugin, Object own) = await probe();
      expect(plugin, 'probe:registered');
      expect(own, 'own:true');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'androidExcludedPlugins keeps a plugin out of the service engine '
    '(#353, #308, #326)',
    (tester) async {
      final (Object plugin, Object own) = await probe(
        excluded: [integrationTestPlugin],
      );
      expect(plugin, 'probe:missing');
      expect(own, 'own:true');
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'a service whose task callback is gone stops instead of staying '
    'a zombie (#340, #366)',
    (tester) async {
      init();
      // What an app update can leave behind: a stored handle that no longer
      // points at a function.
      await const MethodChannel(
        'foreground_task_everywhere/methods',
      ).invokeMethod<void>('startService', <String, dynamic>{
        ...AndroidNotificationOptions(
          channelId: 'p2',
          channelName: 'p2',
        ).toJson(),
        ...options().toJson(),
        'notificationContentTitle': 'p2',
        'notificationContentText': 'no task',
        'callbackHandle': 987654321,
      });
      bool stoppedItself = false;
      for (int k = 0; k < 100; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (k > 5 && !await FlutterForegroundTask.isRunningService) {
          stoppedItself = true;
          break;
        }
      }
      expect(stoppedItself, isTrue);
    },
    skip: !android,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets('manufacturer background settings: none on a stock emulator', (
    tester,
  ) async {
    expect(
      await FlutterForegroundTask.isManufacturerBackgroundSettingsAvailable,
      isFalse,
    );
    expect(
      await FlutterForegroundTask.openManufacturerBackgroundSettings(),
      isFalse,
    );
  }, skip: !android);
}
