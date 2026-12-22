import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';
import 'package:integration_test/integration_test.dart';

import 'android15_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // The task's engine runs this file's code in a second isolate. Let it be
  // destroyed before the run ends, so flutter test reads the results from
  // the right isolate (it lost them, or waited forever, otherwise).
  tearDownAll(() => Future<void>.delayed(const Duration(seconds: 6)));
  setUpEvents();

  testWidgets(
    'a dataSync timeout keeps the service running with its other '
    'types (#350, #345)',
    (tester) async {
      await startService([
        ForegroundServiceTypes.dataSync,
        ForegroundServiceTypes.connectedDevice,
      ]);
      // The budget only runs down while the app is in the background.
      FlutterForegroundTask.minimizeApp();
      await waitFor('timeout:${ForegroundServiceTypes.dataSync.rawValue}', 90);
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(await FlutterForegroundTask.isRunningService, isTrue);
      await waitFor('tick');
      await FlutterForegroundTask.stopService();
    },
    skip: !hasTimeLimits,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
