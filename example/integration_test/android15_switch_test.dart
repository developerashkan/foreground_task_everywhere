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
    'updateService(serviceTypes:) switches away from dataSync '
    'without a restart (PR #386)',
    (tester) async {
      bool timedOut = false;
      events.stream
          .where((e) => '$e'.startsWith('timeout:'))
          .listen((_) => timedOut = true);
      await startService([ForegroundServiceTypes.dataSync]);
      expect(
        await FlutterForegroundTask.updateService(
          serviceTypes: [ForegroundServiceTypes.connectedDevice],
        ),
        isA<ServiceRequestSuccess>(),
      );
      FlutterForegroundTask.minimizeApp();
      // Well past the 15 s dataSync budget CI sets.
      await Future<void>.delayed(const Duration(seconds: 40));
      expect(timedOut, isFalse);
      expect(await FlutterForegroundTask.isRunningService, isTrue);
      await waitFor('tick');
      await FlutterForegroundTask.stopService();
    },
    skip: !hasTimeLimits,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
