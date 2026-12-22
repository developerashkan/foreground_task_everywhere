import 'dart:async';
import 'dart:developer' as dev;
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'core/flutter_foreground_task.dart';
import 'core/flutter_foreground_task_platform_interface.dart';
import 'core/run_journal.dart';

import 'desktop_task_options.dart';
import 'native_bridge.dart';
import 'protocol.dart';
import 'task_isolate.dart';

/// Windows, macOS and Linux implementation of the platform interface.
///
/// You do not use this class directly: add the package to your app and keep
/// calling `FlutterForegroundTask` as usual. The `TaskHandler` runs in a
/// separate Dart isolate; the window can be closed (it is hidden) and the
/// task keeps running, shown by a tray (Windows) or menu bar (macOS) icon.
///
/// The service lives as long as the app's process. It is not a Windows
/// service or a launchd daemon.
class ForegroundTaskDesktop extends FlutterForegroundTaskPlatform
    implements NativeEvents {
  ForegroundTaskDesktop({NativeBridge? bridge})
    : _bridge = bridge ?? MethodChannelNativeBridge();

  /// Called by Flutter's plugin registrant on Windows and macOS.
  static void registerWith() {
    FlutterForegroundTaskPlatform.instance = ForegroundTaskDesktop();
  }

  static DesktopTaskOptions _desktopOptions = const DesktopTaskOptions();

  /// The desktop options in use.
  static DesktopTaskOptions get desktopOptions => _desktopOptions;

  /// Sets desktop-only options. Call before `startService`; if the service
  /// is already running the tray / menu bar icon is updated.
  static Future<void> configure(DesktopTaskOptions options) async {
    _desktopOptions = options;
    final FlutterForegroundTaskPlatform instance =
        FlutterForegroundTaskPlatform.instance;
    if (instance is ForegroundTaskDesktop && instance._running) {
      await instance._bridge.updateIndicator(instance._indicatorArgs());
    }
  }

  /// Whether this process was started by the "launch at login" entry that
  /// `ForegroundTaskOptions.autoRunOnBoot` adds. Use it at startup to start
  /// the service again (the task does not resume by itself after a restart).
  /// On macOS this is always `false`: the system gives no such signal.
  /// On Android and iOS it is always `false`; there, a task started at boot
  /// gets [TaskStarter.system] in [TaskHandler.onStart].
  static Future<bool> wasLaunchedAtLogin() async {
    final FlutterForegroundTaskPlatform instance =
        FlutterForegroundTaskPlatform.instance;
    if (instance is ForegroundTaskDesktop) {
      return instance._bridge.wasLaunchedAtLogin();
    }
    return false;
  }

  final NativeBridge _bridge;
  bool _eventsBound = false;
  bool _running = false;

  String _title = '';
  String _text = '';
  List<Map<String, String>> _buttons = const [];
  Map<String, dynamic>? _progress;
  Timer? _aliveTimer;
  Map<String, dynamic> _action = const {'taskEventType': 1};
  bool _keepAwake = true;
  bool _launchAtLogin = false;
  bool _autoRestart = true;
  Function? _callback;

  _TaskHandle? _task;
  int _autoRestarts = 0;

  /// For tests: whether a task isolate is alive.
  bool get hasTask => _task != null;

  Map<String, dynamic> _indicatorArgs({bool postNotification = false}) => {
    'title': _title,
    'text': _text,
    'buttons': _buttons,
    // null: no progress bar.
    'progress': _progress,
    'postNotification':
        postNotification && _desktopOptions.showSystemNotification,
    'keepAwake': _keepAwake,
    'launchAtLogin': _launchAtLogin,
    'desktop': _desktopOptions.toJson(),
  };

  void _bindEvents() {
    if (_eventsBound) return;
    _bridge.setEventHandler(this);
    _eventsBound = true;
  }

  // ====================== Service ======================

  @override
  Future<void> startService({
    required AndroidNotificationOptions androidNotificationOptions,
    required IOSNotificationOptions iosNotificationOptions,
    required ForegroundTaskOptions foregroundTaskOptions,
    int? serviceId,
    List<ForegroundServiceTypes>? serviceTypes,
    required String notificationTitle,
    required String notificationText,
    NotificationIcon? notificationIcon,
    List<NotificationButton>? notificationButtons,
    String? notificationInitialRoute,
    NotificationProgress? notificationProgress,
    Function? callback,
  }) async {
    if (_running) throw ServiceAlreadyStartedException();
    _bindEvents();
    _title = notificationTitle;
    _text = notificationText;
    _buttons = _encodeButtons(notificationButtons);
    _progress = _encodeProgress(notificationProgress?.toJson());
    _action = foregroundTaskOptions.eventAction.toJson();
    _keepAwake = foregroundTaskOptions.allowWakeLock;
    _launchAtLogin = foregroundTaskOptions.autoRunOnBoot;
    _autoRestart = foregroundTaskOptions.allowAutoRestart;
    _callback = callback;
    _autoRestarts = 0;

    await _bridge.startIndicator(_indicatorArgs(postNotification: true));
    _running = true;
    if (callback != null) {
      await _spawnTask(callback, TaskStarter.developer);
    }
  }

  @override
  Future<void> restartService() async {
    if (!_running) throw ServiceNotStartedException();
    await _destroyTask();
    final Function? callback = _callback;
    if (callback != null) await _spawnTask(callback, TaskStarter.developer);
  }

  @override
  Future<void> updateService({
    ForegroundTaskOptions? foregroundTaskOptions,
    String? notificationTitle,
    String? notificationText,
    NotificationIcon? notificationIcon,
    List<NotificationButton>? notificationButtons,
    String? notificationInitialRoute,
    NotificationProgress? notificationProgress,
    Function? callback,
    List<ForegroundServiceTypes>? serviceTypes,
  }) => _applyUpdate(
    encodeUpdate(
      options: foregroundTaskOptions,
      title: notificationTitle,
      text: notificationText,
      buttons: notificationButtons,
      callback: callback,
      progress: notificationProgress,
    ),
  );

  Future<void> _applyUpdate(Map<Object?, Object?> u) async {
    if (!_running) throw ServiceNotStartedException();
    final String oldTitle = _title;
    final String oldText = _text;
    if (u['title'] != null) _title = u['title'] as String;
    if (u['text'] != null) _text = u['text'] as String;
    if (u['progress'] != null) {
      _progress = _encodeProgress(
        (u['progress'] as Map).cast<String, dynamic>(),
      );
    }
    if (u['buttons'] != null) {
      _buttons = [
        for (final Object? b in u['buttons'] as List)
          {'id': '${(b as Map)['id']}', 'text': '${b['text']}'},
      ];
    }
    if (u['allowWakeLock'] != null) _keepAwake = u['allowWakeLock'] as bool;
    if (u['autoRunOnBoot'] != null) _launchAtLogin = u['autoRunOnBoot'] as bool;
    if (u['allowAutoRestart'] != null) {
      _autoRestart = u['allowAutoRestart'] as bool;
    }
    final Map? action = u['action'] as Map?;
    if (action != null) _action = Map<String, dynamic>.from(action);

    await _bridge.updateIndicator(
      _indicatorArgs(postNotification: _title != oldTitle || _text != oldText),
    );

    // Like Android: a different callback restarts the task, otherwise only
    // the repeat timer is updated.
    final Function? callback = u['callback'] as Function?;
    if (callback != null && callback != _callback) {
      _callback = callback;
      await _destroyTask();
      await _spawnTask(callback, TaskStarter.developer);
    } else if (action != null) {
      _task?.send({kType: kAction, kValue: _action});
    }
  }

  @override
  Future<void> stopService() async {
    if (!_running) throw ServiceNotStartedException();
    await _destroyTask();
    await _bridge.stopIndicator();
    _running = false;
  }

  @override
  Future<bool> get isRunningService async => _running;

  @override
  Future<bool> get attachedActivity async => true;

  @override
  void setTaskHandler(TaskHandler handler) {
    // In the main isolate there is no task to attach to. This happens when
    // the callback is (wrongly) run on the main isolate; the task isolate
    // has its own platform instance (TaskIsolatePlatform).
    dev.log(
      'setTaskHandler was called outside the task isolate and is ignored.',
      name: 'foreground_task_everywhere',
    );
  }

  // ====================== Task isolate ======================

  Future<void> _spawnTask(Function callback, TaskStarter starter) async {
    // The journal lives in the main isolate on desktop: it outlives the task
    // isolate, and plugins such as shared_preferences work here.
    await RunJournal.begin();
    _aliveTimer?.cancel();
    _aliveTimer = Timer.periodic(RunJournal.aliveInterval, (_) {
      RunJournal.alive();
    });
    final _TaskHandle task = _TaskHandle();
    _task = task;
    task.fromTask.listen((Object? m) => _onTaskMessage(task, m));
    task.errors.listen((Object? e) {
      dev.log('Task isolate error: $e', name: 'foreground_task_everywhere');
    });
    task.exits.listen((_) => _onTaskExit(task));

    RootIsolateToken? token;
    try {
      token = RootIsolateToken.instance;
    } catch (_) {
      token = null;
    }

    try {
      task.isolate = await Isolate.spawn<List<Object?>>(
        taskIsolateMain,
        [token, task.fromTask.sendPort, callback, _action, starter.index],
        debugName: 'flutter_foreground_task',
        errorsAreFatal: false,
        onExit: task.exits.sendPort,
        onError: task.errors.sendPort,
      );
    } catch (e) {
      task.close();
      if (identical(_task, task)) _task = null;
      rethrow;
    }
  }

  void _onTaskMessage(_TaskHandle task, Object? message) {
    if (message is! Map) return;
    final Object? value = message[kValue];
    switch (message[kType]) {
      case kPort:
        task.attachPort(value as SendPort);
      case kDestroyed:
        if (!task.destroyed.isCompleted) task.destroyed.complete();
      case kUpdate:
        _applyUpdate(value as Map).catchError(_logError);
      case kStop:
        if (_running) stopService().catchError(_logError);
      case kRestart:
        if (_running) restartService().catchError(_logError);
      case kLaunch:
        launchApp();
      case kMinimize:
        minimizeApp();
      case kData:
        if (value != null) sendDataToTask(value);
    }
  }

  /// The task isolate ended. If nobody asked for that (it crashed or called
  /// Isolate.exit) and allowAutoRestart is on, start it again, like the
  /// Android plugin restarts a killed service. Give up after 5 tries.
  void _onTaskExit(_TaskHandle task) {
    task.close();
    if (!identical(_task, task)) return;
    _task = null;
    // The run stays noted as running: it did not end cleanly (killed).
    _aliveTimer?.cancel();
    _aliveTimer = null;
    if (task.stopping || !_running || !_autoRestart) return;
    final Function? callback = _callback;
    if (callback == null || _autoRestarts >= 5) return;
    _autoRestarts++;
    _spawnTask(callback, TaskStarter.system).catchError(_logError);
  }

  Future<void> _destroyTask({bool isTimeout = false}) async {
    final _TaskHandle? task = _task;
    if (task == null) return;
    _aliveTimer?.cancel();
    _aliveTimer = null;
    await RunJournal.end(
      isTimeout ? ServiceStopReason.timeout : ServiceStopReason.stopped,
    );
    task.stopping = true;
    _task = null;
    task.send({kType: kDestroy, kValue: isTimeout});
    // Give onDestroy time to finish, but do not hang stopService forever.
    await task.destroyed.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {},
    );
    task.isolate?.kill(priority: Isolate.immediate);
    task.close();
  }

  // ====================== Native events ======================

  @override
  void onIndicatorPressed() => _task?.send({kType: kPressed});

  @override
  void onButtonPressed(String id) => _task?.send({kType: kButton, kValue: id});

  @override
  void onQuitRequested() {
    () async {
      if (_running) await stopService();
      await _bridge.quitApp();
    }().catchError(_logError);
  }

  // ====================== Communication ======================

  @override
  void sendDataToTask(Object data) => _task?.send({kType: kData, kValue: data});

  // ====================== Utility ======================

  @override
  void minimizeApp() => _bridge.hideWindow().catchError(_logError);

  @override
  Future<bool> launchApp([String? route]) =>
      _bridge.showWindow().then((_) => true).catchError((Object e) {
        _logError(e);
        return false;
      });

  @override
  void setOnLockScreenVisibility(bool isVisible) {}

  @override
  Future<bool> get isAppOnForeground => _bridge.isWindowVisible();

  @override
  void wakeUpScreen() {}

  @override
  Future<bool> get isIgnoringBatteryOptimizations async => true;

  @override
  Future<BackgroundCapabilities> getBackgroundCapabilities() async =>
      const BackgroundCapabilities(mode: BackgroundMode.continuous);

  @override
  Future<bool> openIgnoreBatteryOptimizationSettings() async => true;

  @override
  Future<bool> requestIgnoreBatteryOptimization() async => true;

  @override
  Future<bool> get canDrawOverlays async => true;

  @override
  Future<bool> openSystemAlertWindowSettings() async => true;

  @override
  Future<NotificationPermission> checkNotificationPermission() async =>
      NotificationPermission.granted;

  @override
  Future<NotificationPermission> requestNotificationPermission() async =>
      NotificationPermission.granted;

  @override
  Future<bool> get canScheduleExactAlarms async => true;

  @override
  Future<bool> openAlarmsAndRemindersSettings() async => true;

  /// A progress map for the native side, or null for no bar
  /// (NotificationProgress.none()).
  static Map<String, dynamic>? _encodeProgress(Map<String, dynamic>? p) {
    if (p == null) return null;
    final int max = (p['max'] as num?)?.toInt() ?? 0;
    final bool indeterminate = p['indeterminate'] == true;
    if (!indeterminate && max <= 0) return null;
    final int progress = ((p['progress'] as num?)?.toInt() ?? 0).clamp(0, max);
    return {'max': max, 'progress': progress, 'indeterminate': indeterminate};
  }

  /// For tests: what the native side last showed.
  @visibleForTesting
  static Future<Map<String, dynamic>> debugNativeState() async {
    final FlutterForegroundTaskPlatform instance =
        FlutterForegroundTaskPlatform.instance;
    if (instance is ForegroundTaskDesktop) return instance._bridge.debugState();
    return {};
  }

  static List<Map<String, String>> _encodeButtons(
    List<NotificationButton>? buttons,
  ) => [
    for (final NotificationButton b in buttons ?? const [])
      {'id': b.id, 'text': b.text},
  ];

  static void _logError(Object e, [StackTrace? s]) {
    dev.log('$e${s == null ? '' : '\n$s'}', name: 'foreground_task_everywhere');
  }
}

/// One running task isolate and its ports.
class _TaskHandle {
  final ReceivePort fromTask = ReceivePort();
  final ReceivePort errors = ReceivePort();
  final ReceivePort exits = ReceivePort();
  final Completer<void> destroyed = Completer<void>();
  final List<Object?> _outbox = [];
  Isolate? isolate;
  SendPort? _toTask;
  bool stopping = false;

  void attachPort(SendPort port) {
    _toTask = port;
    _outbox.forEach(port.send);
    _outbox.clear();
  }

  /// Sends to the task, or queues until the task has sent its port.
  void send(Object? message) {
    final SendPort? port = _toTask;
    if (port == null) {
      _outbox.add(message);
    } else {
      port.send(message);
    }
  }

  void close() {
    fromTask.close();
    errors.close();
    exits.close();
    if (!destroyed.isCompleted) destroyed.complete();
  }
}
