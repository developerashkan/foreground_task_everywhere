// The web implementation. Compiled only into web builds (pubspec.yaml names
// it as the web pluginClass), so it may use dart:js_interop.
//
// A browser cannot keep work running after the tab is closed, so this is
// not a foreground service. What it does:
// - runs the TaskHandler in the page while the tab (or installed PWA) is
//   open, also when the tab is in the background: the repeat events come
//   from a small Web Worker, whose timers browsers do not slow down the way
//   they slow down timers of hidden tabs;
// - holds a Web Lock while the service runs, which keeps Chromium from
//   freezing or discarding the tab;
// - shows the notification as a system notification when the user allowed
//   notifications (no buttons: those need a service worker);
// - notes a closed tab as ServiceStopReason.appTerminated and calls
//   onDestroy, without waiting for it.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:web/web.dart' as web;

import '../core/flutter_foreground_task.dart';
import '../core/flutter_foreground_task_platform_interface.dart';
import '../core/run_journal.dart';

/// The web implementation of foreground_task_everywhere.
class ForegroundTaskWeb extends FlutterForegroundTaskPlatform {
  /// Registers this class as the platform implementation.
  static void registerWith(Registrar registrar) {
    FlutterForegroundTaskPlatform.instance = ForegroundTaskWeb();
  }

  static const String _kLockName = 'foreground_task_everywhere';
  static const String _kTag = 'foreground_task_everywhere';
  static const String _kWorkerSource = '''
let t = null;
onmessage = (e) => {
  if (t !== null) clearInterval(t);
  t = null;
  if (e.data > 0) t = setInterval(() => postMessage(0), e.data);
};
''';

  bool _running = false;
  String _title = '';
  String _text = '';
  String _progressSuffix = '';
  Map<String, dynamic> _action = const {};
  Function? _callback;
  TaskHandler? _handler;
  bool _waitingForHandler = false;
  bool _started = false;
  final List<Object> _pendingData = [];

  web.Worker? _worker;
  Timer? _fallbackTimer;
  Completer<void>? _lockRelease;
  web.Notification? _notification;
  JSFunction? _onPageHide;

  /// For tests: whether a Web Lock is held for the running service.
  bool get debugHoldsLock => _lockRelease != null;

  /// For tests: "worker" or "timer", where the repeat events come from.
  String? debugTickSource;

  /// For tests: what happened, in order.
  final List<String> debugLog = [];

  void _log(String s) {
    debugLog.add(s);
    if (debugLog.length > 200) debugLog.removeAt(0);
  }

  Timer? _workerWatchdog;
  int _workerTicks = 0;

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
    _running = true;
    _title = notificationTitle;
    _text = notificationText;
    _progressSuffix = _suffix(notificationProgress);
    _action = foregroundTaskOptions.eventAction.toJson();
    _callback = callback;
    _holdLock();
    _listenPageHide();
    _showNotification();
    if (callback != null) await _startTask(callback, TaskStarter.developer);
  }

  @override
  Future<void> restartService() async {
    if (!_running) throw ServiceNotStartedException();
    await _destroyTask();
    final Function? callback = _callback;
    if (callback != null) await _startTask(callback, TaskStarter.developer);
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
  }) async {
    if (!_running) throw ServiceNotStartedException();
    final bool textChanged =
        (notificationTitle != null && notificationTitle != _title) ||
        (notificationText != null && notificationText != _text);
    _title = notificationTitle ?? _title;
    _text = notificationText ?? _text;
    if (notificationProgress != null) {
      _progressSuffix = _suffix(notificationProgress);
    }
    if (textChanged || notificationProgress != null) _showNotification();
    if (callback != null && callback != _callback) {
      _callback = callback;
      await _destroyTask();
      await _startTask(callback, TaskStarter.developer);
    } else if (foregroundTaskOptions != null) {
      _action = foregroundTaskOptions.eventAction.toJson();
      if (_started) _schedule();
    }
  }

  @override
  Future<void> stopService() async {
    if (!_running) throw ServiceNotStartedException();
    await _destroyTask();
    _closeNotification();
    _releaseLock();
    _unlistenPageHide();
    _running = false;
  }

  @override
  Future<bool> get isRunningService async => _running;

  @override
  Future<bool> get attachedActivity async => true;

  // ====================== Task ======================

  Future<void> _startTask(Function callback, TaskStarter starter) async {
    _log('startTask');
    await RunJournal.begin();
    _log('journal begun');
    _handler = null;
    _started = false;
    _waitingForHandler = true;
    try {
      // The callback calls FlutterForegroundTask.setTaskHandler, which
      // lands in setTaskHandler below: there is one isolate on the web.
      Function.apply(callback, const []);
    } catch (e, s) {
      dev.log(
        'The task callback threw: $e\n$s',
        name: 'foreground_task_everywhere',
      );
    }
    final TaskHandler? handler = _handler;
    _log(
      handler == null ? 'no handler after the callback' : 'handler attached',
    );
    if (handler != null) await _onAttached(handler, starter);
  }

  @override
  void setTaskHandler(TaskHandler handler) {
    if (!_waitingForHandler) {
      dev.log(
        'setTaskHandler was called while no task was starting; ignored.',
        name: 'foreground_task_everywhere',
      );
      return;
    }
    _waitingForHandler = false;
    _handler = handler;
  }

  Future<void> _onAttached(TaskHandler handler, TaskStarter starter) async {
    await _guard(() => handler.onStart(DateTime.timestamp(), starter));
    _log('onStart done');
    if (!identical(_handler, handler)) return;
    _started = true;
    _schedule();
    final List<Object> queued = List.of(_pendingData);
    _pendingData.clear();
    queued.forEach(sendDataToTask);
  }

  void _schedule() {
    _stopTicks();
    final TaskHandler? handler = _handler;
    if (handler == null) return;
    final int type = _action['taskEventType'] as int? ?? 1;
    if (type == ForegroundTaskEventType.once.value) {
      _tick();
    } else if (type == ForegroundTaskEventType.repeat.value) {
      final int ms = (_action['taskEventInterval'] as int? ?? 5000).clamp(
        1,
        1 << 30,
      );
      final web.Worker? worker = _startWorker();
      if (worker != null) {
        debugTickSource = 'worker';
        _workerTicks = 0;
        worker.postMessage(ms.toJS);
        // A worker can be refused without an exception (a Content Security
        // Policy without worker-src blob:, a sandboxed frame): if it has not
        // ticked by then, use a page timer instead of going silent.
        _workerWatchdog = Timer(Duration(milliseconds: ms * 3 + 1000), () {
          if (_workerTicks == 0 && _handler != null) {
            _useTimer(ms, 'no tick from the worker');
          }
        });
      } else {
        _useTimer(ms, 'no worker');
      }
    }
  }

  void _useTimer(int ms, String why) {
    _log('page timer: $why');
    debugTickSource = 'timer';
    _workerWatchdog?.cancel();
    _workerWatchdog = null;
    _worker?.terminate();
    _worker = null;
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer.periodic(Duration(milliseconds: ms), (_) => _tick());
  }

  void _tick() {
    final TaskHandler? handler = _handler;
    if (handler == null || !_started) return;
    unawaited(RunJournal.alive());
    _guard(() => handler.onRepeatEvent(DateTime.timestamp()));
  }

  web.Worker? _startWorker() {
    try {
      web.Worker? worker = _worker;
      if (worker == null) {
        final web.Blob blob = web.Blob(
          [_kWorkerSource.toJS].toJS,
          web.BlobPropertyBag(type: 'text/javascript'),
        );
        final String url = web.URL.createObjectURL(blob);
        worker = web.Worker(url.toJS);
        web.URL.revokeObjectURL(url);
        worker.onmessage = ((web.MessageEvent _) {
          _workerTicks++;
          _tick();
        }).toJS;
        worker.onerror = ((web.Event e) {
          _log('worker error: ${e.type}');
          final int ms = _action['taskEventInterval'] as int? ?? 5000;
          if (_handler != null) _useTimer(ms.clamp(1, 1 << 30), 'worker error');
        }).toJS;
        _worker = worker;
        _log('worker created');
      }
      return worker;
    } catch (e) {
      // For example a Content-Security-Policy without worker-src blob:.
      dev.log(
        'No Web Worker ($e); repeat events use a page timer, which the '
        'browser slows down in background tabs.',
        name: 'foreground_task_everywhere',
      );
      return null;
    }
  }

  void _stopTicks() {
    _workerWatchdog?.cancel();
    _workerWatchdog = null;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _worker?.postMessage(0.toJS);
  }

  Future<void> _destroyTask({
    ServiceStopReason reason = ServiceStopReason.stopped,
  }) async {
    _stopTicks();
    _worker?.terminate();
    _worker = null;
    _waitingForHandler = false;
    final TaskHandler? handler = _handler;
    _handler = null;
    _started = false;
    _pendingData.clear();
    if (handler == null) return;
    await RunJournal.end(reason);
    await _guard(() => handler.onDestroy(DateTime.timestamp(), false));
  }

  Future<void> _guard(FutureOr<void> Function() f) async {
    try {
      await f();
    } catch (e, s) {
      dev.log('Task error: $e\n$s', name: 'foreground_task_everywhere');
    }
  }

  // ====================== Closing the tab ======================

  void _listenPageHide() {
    if (_onPageHide != null) return;
    final JSFunction f = ((web.Event _) => _onTabClosed()).toJS;
    _onPageHide = f;
    web.window.addEventListener('pagehide', f);
  }

  void _unlistenPageHide() {
    final JSFunction? f = _onPageHide;
    if (f != null) web.window.removeEventListener('pagehide', f);
    _onPageHide = null;
  }

  /// The tab is being closed (or the page left). Nothing async finishes
  /// now, so the stop is written to localStorage directly, in the format of
  /// shared_preferences, and onDestroy is called without waiting for it.
  void _onTabClosed() {
    final TaskHandler? handler = _handler;
    if (handler == null) return;
    try {
      final web.Storage storage = web.window.localStorage;
      const String run = 'flutter.foreground_task_everywhere.journal.run';
      int? startedAt;
      final String? stored = storage.getItem(run);
      if (stored != null) {
        final Object? inner = jsonDecode(stored);
        if (inner is String) {
          startedAt = (jsonDecode(inner) as Map)['startedAt'] as int?;
        }
      }
      final ServiceStopInfo info = ServiceStopInfo(
        reason: ServiceStopReason.appTerminated,
        time: DateTime.now(),
        startedAt: startedAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(startedAt),
      );
      storage.setItem(
        'flutter.foreground_task_everywhere.journal.lastStop',
        jsonEncode(jsonEncode(info.toJson())),
      );
      storage.removeItem(run);
    } catch (e) {
      dev.log(
        'Could not note the closed tab: $e',
        name: 'foreground_task_everywhere',
      );
    }
    _stopTicks();
    _handler = null;
    _guard(() => handler.onDestroy(DateTime.timestamp(), false));
  }

  /// For tests: what closing the tab does.
  void debugSimulateTabClose() => _onTabClosed();

  // ====================== Web Lock ======================

  void _holdLock() {
    if (_lockRelease != null) return;
    try {
      final JSObject navigator = web.window.navigator as JSObject;
      if (!navigator.has('locks')) return;
      final Completer<void> release = Completer<void>();
      _lockRelease = release;
      JSPromise<JSAny?> granted(web.Lock? lock) => release.future.toJS;
      web.window.navigator.locks.request(_kLockName, granted.toJS);
    } catch (e) {
      _lockRelease = null;
      dev.log('No Web Lock: $e', name: 'foreground_task_everywhere');
    }
  }

  void _releaseLock() {
    final Completer<void>? release = _lockRelease;
    _lockRelease = null;
    if (release != null && !release.isCompleted) release.complete();
  }

  // ====================== Notification ======================

  static bool get _hasNotifications =>
      (web.window as JSObject).has('Notification');

  String _suffix(NotificationProgress? p) {
    if (p == null) return '';
    final Map<String, dynamic> m = p.toJson();
    if (m['indeterminate'] == true) return ' (…)';
    final int max = (m['max'] as num?)?.toInt() ?? 0;
    if (max <= 0) return '';
    final int value = ((m['progress'] as num?)?.toInt() ?? 0).clamp(0, max);
    return ' (${value * 100 ~/ max}%)';
  }

  /// For tests: the title the notification has, with the progress.
  String get debugNotificationTitle => _title + _progressSuffix;

  void _showNotification() {
    if (!_hasNotifications || web.Notification.permission != 'granted') return;
    try {
      final web.Notification n = web.Notification(
        debugNotificationTitle,
        web.NotificationOptions(body: _text, tag: _kTag, silent: true),
      );
      n.onclick = ((web.Event _) {
        web.window.focus();
        final TaskHandler? handler = _handler;
        if (handler != null) _guard(handler.onNotificationPressed);
      }).toJS;
      _notification = n;
    } catch (e) {
      dev.log('No notification: $e', name: 'foreground_task_everywhere');
    }
  }

  void _closeNotification() {
    _notification?.close();
    _notification = null;
  }

  // ====================== Communication ======================

  @override
  void sendDataToTask(Object data) {
    final TaskHandler? handler = _handler;
    if (handler == null) return;
    if (!_started) {
      _pendingData.add(data);
      return;
    }
    Object value = data;
    if (data is List || data is Map || data is Set) {
      try {
        value = jsonDecode(jsonEncode(data is Set ? data.toList() : data));
      } catch (_) {}
    }
    _guard(() => handler.onReceiveData(value));
  }

  // ====================== Utility ======================

  @override
  void minimizeApp() {}

  @override
  Future<bool> launchApp([String? route]) async {
    web.window.focus();
    return web.document.visibilityState == 'visible';
  }

  @override
  void setOnLockScreenVisibility(bool isVisible) {}

  @override
  Future<bool> get isAppOnForeground async =>
      web.document.visibilityState == 'visible';

  @override
  void wakeUpScreen() {}

  @override
  Future<BackgroundCapabilities> getBackgroundCapabilities() async =>
      const BackgroundCapabilities(mode: BackgroundMode.none);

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

  static NotificationPermission _permission(String p) => switch (p) {
    'granted' => NotificationPermission.granted,
    'denied' => NotificationPermission.permanently_denied,
    _ => NotificationPermission.denied,
  };

  @override
  Future<NotificationPermission> checkNotificationPermission() async {
    if (!_hasNotifications) return NotificationPermission.permanently_denied;
    return _permission(web.Notification.permission);
  }

  @override
  Future<NotificationPermission> requestNotificationPermission() async {
    if (!_hasNotifications) return NotificationPermission.permanently_denied;
    final JSString result = await web.Notification.requestPermission().toDart;
    return _permission(result.toDart);
  }

  @override
  Future<bool> get canScheduleExactAlarms async => true;

  @override
  Future<bool> openAlarmsAndRemindersSettings() async => true;
}
