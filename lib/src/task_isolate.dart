import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'core/flutter_foreground_task.dart';
import 'core/flutter_foreground_task_platform_interface.dart';

import 'native_bridge.dart';
import 'protocol.dart';

/// The entry point of the task isolate. It is spawned by the main isolate
/// when the service starts with a `callback`, and runs that callback, which
/// is expected to call `FlutterForegroundTask.setTaskHandler`.
///
/// [args]: root isolate token (or null), SendPort to the main isolate, the
/// user callback, the event action as JSON, the [TaskStarter] index.
@pragma('vm:entry-point')
void taskIsolateMain(List<Object?> args) {
  final RootIsolateToken? token = args[0] as RootIsolateToken?;
  final SendPort toMain = args[1] as SendPort;
  final Function callback = args[2] as Function;
  final Map<String, dynamic> action = Map<String, dynamic>.from(args[3] as Map);
  final TaskStarter starter = TaskStarter.values[args[4] as int];

  if (token != null) {
    // Lets the task call plugins (shared_preferences, http clients with
    // native parts, ...) through platform channels.
    BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  }
  // Registers the Dart parts of other plugins in this isolate. This also
  // runs our own registerWith, so set the task-side platform afterwards.
  DartPluginRegistrant.ensureInitialized();

  final TaskRuntime runtime = TaskRuntime(toMain, action, starter);
  FlutterForegroundTaskPlatform.instance = TaskIsolatePlatform(runtime);
  toMain.send({kType: kPort, kValue: runtime.port.sendPort});

  Function.apply(callback, const []);
}

/// Drives a [TaskHandler] inside the task isolate: calls onStart, runs the
/// repeat timer and turns messages from the main isolate into callbacks.
/// The timing follows the Android implementation of flutter_foreground_task:
/// `once` fires right after onStart, `repeat` waits one interval first.
class TaskRuntime {
  TaskRuntime(this.toMain, Map<String, dynamic> action, this.starter)
    : _action = action {
    port.listen(_onMessage);
  }

  final SendPort toMain;
  final TaskStarter starter;
  final ReceivePort port = ReceivePort();

  Map<String, dynamic> _action;
  TaskHandler? _handler;
  Timer? _timer;
  bool _started = false;
  bool destroyed = false;
  final List<Map<Object?, Object?>> _pending = [];

  Future<void> attach(TaskHandler handler) async {
    if (_handler != null || destroyed) return;
    _handler = handler;
    await _guard(() => handler.onStart(DateTime.timestamp(), starter));
    _started = true;
    if (destroyed) return;
    _schedule();
    final List<Map<Object?, Object?>> queued = List.of(_pending);
    _pending.clear();
    queued.forEach(_dispatch);
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final TaskHandler? handler = _handler;
    if (handler == null || destroyed) return;
    final int type = _action['taskEventType'] as int? ?? 1;
    if (type == ForegroundTaskEventType.once.value) {
      _guard(() => handler.onRepeatEvent(DateTime.timestamp()));
    } else if (type == ForegroundTaskEventType.repeat.value) {
      final int ms = _action['taskEventInterval'] as int? ?? 5000;
      _timer = Timer.periodic(Duration(milliseconds: ms < 1 ? 1 : ms), (_) {
        _guard(() => handler.onRepeatEvent(DateTime.timestamp()));
      });
    }
  }

  void _onMessage(Object? message) {
    if (message is! Map) return;
    if (message[kType] == kDestroy) {
      _destroy(message[kValue] == true);
    } else if (!_started) {
      _pending.add(message);
    } else {
      _dispatch(message);
    }
  }

  void _dispatch(Map<Object?, Object?> message) {
    final TaskHandler? handler = _handler;
    if (handler == null || destroyed) return;
    switch (message[kType]) {
      case kData:
        _guard(
          () => handler.onReceiveData(_normalize(message[kValue]) ?? Object()),
        );
      case kButton:
        _guard(() => handler.onNotificationButtonPressed('${message[kValue]}'));
      case kPressed:
        _guard(handler.onNotificationPressed);
      case kAction:
        _action = Map<String, dynamic>.from(message[kValue] as Map);
        _schedule();
    }
  }

  Future<void> _destroy(bool isTimeout) async {
    if (destroyed) return;
    destroyed = true;
    _timer?.cancel();
    _timer = null;
    final TaskHandler? handler = _handler;
    if (handler != null) {
      await _guard(() => handler.onDestroy(DateTime.timestamp(), isTimeout));
    }
    toMain.send({kType: kDestroyed});
    port.close();
  }

  /// Same as the Android plugin: collections are passed through JSON so the
  /// handler sees plain `List` / `Map<String, dynamic>` values.
  static Object? _normalize(Object? data) {
    if (data is List || data is Map || data is Set) {
      try {
        return jsonDecode(jsonEncode(data is Set ? data.toList() : data));
      } catch (e, s) {
        dev.log(
          'onReceiveData error: $e\n$s',
          name: 'foreground_task_everywhere',
        );
      }
    }
    return data;
  }

  static Future<void> _guard(FutureOr<void> Function() body) async {
    try {
      await body();
    } catch (e, s) {
      dev.log('TaskHandler error: $e\n$s', name: 'foreground_task_everywhere');
    }
  }
}

/// The `FlutterForegroundTaskPlatform` seen by code running in the task
/// isolate. Service state lives in the main isolate, so state-changing calls
/// are forwarded there.
class TaskIsolatePlatform extends FlutterForegroundTaskPlatform {
  TaskIsolatePlatform(this.runtime, [NativeBridge? bridge])
    : _bridge = bridge ?? MethodChannelNativeBridge();

  final TaskRuntime runtime;
  final NativeBridge _bridge;

  void _send(String type, [Object? value]) =>
      runtime.toMain.send({kType: type, kValue: value});

  @override
  void setTaskHandler(TaskHandler handler) => runtime.attach(handler);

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
    throw UnsupportedError('startService cannot be called from the task.');
  }

  @override
  Future<void> restartService() async => _send(kRestart);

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
  }) async {
    _send(
      kUpdate,
      encodeUpdate(
        options: foregroundTaskOptions,
        title: notificationTitle,
        text: notificationText,
        buttons: notificationButtons,
        callback: callback,
        progress: notificationProgress,
      ),
    );
  }

  @override
  Future<void> stopService() async => _send(kStop);

  @override
  Future<bool> get isRunningService async => !runtime.destroyed;

  @override
  Future<bool> get attachedActivity async => true;

  @override
  void sendDataToTask(Object data) => _send(kData, data);

  @override
  void minimizeApp() => _send(kMinimize);

  @override
  Future<bool> launchApp([String? route]) async {
    _send(kLaunch);
    return true;
  }

  @override
  void setOnLockScreenVisibility(bool isVisible) {}

  @override
  Future<bool> get isAppOnForeground => _bridge.isWindowVisible();

  @override
  void wakeUpScreen() {}

  @override
  Future<bool> get isIgnoringBatteryOptimizations async => true;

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
}
