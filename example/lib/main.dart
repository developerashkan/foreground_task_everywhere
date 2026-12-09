import 'dart:io';

// material_ui replaces this import in newer Flutter; keep it for 3.44+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:foreground_task_everywhere/foreground_task_everywhere.dart';

/// Where the task writes a line every second, so you can see it keeps
/// running after the window is closed.
File heartbeatFile() => File(
  '${Directory.systemTemp.path}${Platform.pathSeparator}foreground_task_everywhere_heartbeat.log',
);

// --------------------------------------------------------------- the task

@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(CounterTaskHandler());
}

class CounterTaskHandler extends TaskHandler {
  int _count = 0;

  void _log(String line) => heartbeatFile().writeAsStringSync(
    '${DateTime.now().toIso8601String()} $line\n',
    mode: FileMode.append,
    flush: true,
  );

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    _log('start ${starter.name}');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    _count++;
    _log('tick $_count');
    FlutterForegroundTask.updateService(
      notificationTitle: 'Counter task',
      notificationText: 'Running for $_count s',
    );
    FlutterForegroundTask.sendDataToMain(_count);
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _log('destroy');
  }

  @override
  void onReceiveData(Object data) {
    if (data == 'reset') _count = 0;
    _log('data $data');
  }

  @override
  void onNotificationButtonPressed(String id) {
    _log('button $id');
    if (id == 'reset') _count = 0;
    if (id == 'stop') FlutterForegroundTask.stopService();
  }

  @override
  void onNotificationPressed() => _log('pressed');
}

// --------------------------------------------------------------- the app

void initForegroundTask() {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'counter',
      channelName: 'Counter task',
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.repeat(1000),
      allowWakeLock: true,
      autoRunOnBoot: true,
    ),
  );
  ForegroundTaskDesktop.configure(const DesktopTaskOptions());
}

Future<ServiceRequestResult> startCounterTask() =>
    FlutterForegroundTask.startService(
      notificationTitle: 'Counter task',
      notificationText: 'Starting',
      notificationButtons: const [
        NotificationButton(id: 'reset', text: 'Reset counter'),
        NotificationButton(id: 'stop', text: 'Stop task'),
      ],
      callback: startCallback,
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  initForegroundTask();
  // Started by "launch at login" (autoRunOnBoot): resume the task right
  // away, without waiting for the UI.
  if (await ForegroundTaskDesktop.wasLaunchedAtLogin()) {
    await startCounterTask();
  }
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'foreground_task_everywhere',
    theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
    home: const HomePage(),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _running = false;
  Object? _lastCount;

  @override
  void initState() {
    super.initState();
    FlutterForegroundTask.addTaskDataCallback(_onData);
    _refresh();
  }

  @override
  void dispose() {
    FlutterForegroundTask.removeTaskDataCallback(_onData);
    super.dispose();
  }

  void _onData(Object data) => setState(() => _lastCount = data);

  Future<void> _refresh() async {
    final bool running = await FlutterForegroundTask.isRunningService;
    if (mounted) setState(() => _running = running);
  }

  Future<void> _start() async {
    final ServiceRequestResult r = await startCounterTask();
    if (r is ServiceRequestFailure && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${r.error}')));
    }
    await _refresh();
  }

  Future<void> _stop() async {
    await FlutterForegroundTask.stopService();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Foreground task on desktop')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _running ? 'The task is running.' : 'The task is stopped.',
              style: text.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text('Last count from the task: ${_lastCount ?? '-'}'),
            const SizedBox(height: 8),
            Text(
              'Start the task, then close this window: it hides, and the '
              'task keeps counting. Use the tray / menu bar icon to open the '
              'window again or quit.',
              style: text.bodyMedium,
            ),
            const SizedBox(height: 8),
            SelectableText(
              'Heartbeat file: ${heartbeatFile().path}',
              style: text.bodySmall,
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton(
                  onPressed: _running ? null : _start,
                  child: const Text('Start task'),
                ),
                OutlinedButton(
                  onPressed: _running ? _stop : null,
                  child: const Text('Stop task'),
                ),
                OutlinedButton(
                  onPressed: _running
                      ? () => FlutterForegroundTask.sendDataToTask('reset')
                      : null,
                  child: const Text('Send "reset"'),
                ),
                OutlinedButton(
                  onPressed: FlutterForegroundTask.minimizeApp,
                  child: const Text('Hide window'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
