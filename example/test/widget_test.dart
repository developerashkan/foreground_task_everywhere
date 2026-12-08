import 'package:flutter_test/flutter_test.dart';
import 'package:foreground_task_desktop_example/main.dart';

void main() {
  test('heartbeat file lives in the temp directory', () {
    expect(heartbeatFile().path, contains('foreground_task_desktop_heartbeat'));
  });
}
