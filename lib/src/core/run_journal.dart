import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;

import 'package:shared_preferences/shared_preferences.dart';

import 'models/service_stop.dart';

/// Notes on disk when a run of the task starts, that it is still alive, and
/// why it ended. A run that is still noted as running when the next one
/// starts (or when the app asks while no service runs) ended without a clean
/// stop: it was killed.
///
/// Never throws: a failure here must not stop the task.
class RunJournal {
  RunJournal._();

  static const String _kRun = 'foreground_task_everywhere.journal.run';
  static const String _kLastStop =
      'foreground_task_everywhere.journal.lastStop';
  static const Duration aliveInterval = Duration(seconds: 30);

  static DateTime? _lastAlive;

  /// Storage must never hold up the task: give up after [_kTimeout] (the
  /// task then starts or stops without a note).
  static const Duration _kTimeout = Duration(seconds: 2);

  /// [reload] re-reads the store, which is needed only to see what another
  /// engine or isolate wrote (getLastStop in the UI reading the task's
  /// notes). The task's own notes are written by the engine that wrote the
  /// run, and on iOS a stop must be noted within the ~3 s the app has left,
  /// so they skip it.
  static Future<SharedPreferences> _prefs({bool reload = false}) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance()
        .timeout(_kTimeout);
    if (reload) await prefs.reload().timeout(_kTimeout);
    return prefs;
  }

  static Map<String, dynamic>? _readRun(SharedPreferences prefs) {
    final String? s = prefs.getString(_kRun);
    if (s == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return null;
    }
  }

  static ServiceStopInfo _killed(Map<String, dynamic> run) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int? started = run['startedAt'] as int?;
    return ServiceStopInfo(
      reason: ServiceStopReason.killed,
      time: DateTime.fromMillisecondsSinceEpoch(run['aliveAt'] as int? ?? now),
      startedAt: started == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(started),
    );
  }

  /// A run starts. A previous run that did not end cleanly is noted as
  /// killed first.
  static Future<void> begin() async {
    try {
      final SharedPreferences prefs = await _prefs();
      final Map<String, dynamic>? previous = _readRun(prefs);
      if (previous != null) {
        await prefs.setString(
          _kLastStop,
          jsonEncode(_killed(previous).toJson()),
        );
      }
      final int now = DateTime.now().millisecondsSinceEpoch;
      _lastAlive = DateTime.now();
      await prefs.setString(
        _kRun,
        jsonEncode({'startedAt': now, 'aliveAt': now}),
      );
    } catch (e) {
      dev.log('foreground_task_everywhere: run journal: $e');
    }
  }

  /// The task is still running. Written at most every [aliveInterval].
  static Future<void> alive() async {
    final DateTime now = DateTime.now();
    final DateTime? last = _lastAlive;
    // A little less than the interval, so a timer of [aliveInterval] writes.
    if (last != null &&
        now.difference(last) < aliveInterval - const Duration(seconds: 1)) {
      return;
    }
    _lastAlive = now;
    try {
      final SharedPreferences prefs = await _prefs();
      final Map<String, dynamic>? run = _readRun(prefs);
      if (run == null) return;
      run['aliveAt'] = now.millisecondsSinceEpoch;
      await prefs.setString(_kRun, jsonEncode(run));
    } catch (e) {
      dev.log('foreground_task_everywhere: run journal: $e');
    }
  }

  /// The run ends cleanly, for [reason]. Written before onDestroy runs, so
  /// the reason is kept even if onDestroy is cut off.
  static Future<void> end(ServiceStopReason reason) async {
    _lastAlive = null;
    try {
      final SharedPreferences prefs = await _prefs();
      final Map<String, dynamic>? run = _readRun(prefs);
      final int? started = run?['startedAt'] as int?;
      final ServiceStopInfo info = ServiceStopInfo(
        reason: reason,
        time: DateTime.now(),
        startedAt: started == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(started),
      );
      await prefs.setString(_kLastStop, jsonEncode(info.toJson()));
      await prefs.remove(_kRun);
    } catch (e) {
      dev.log('foreground_task_everywhere: run journal: $e');
    }
  }

  /// How the last run ended. [running] tells whether a service runs now: a
  /// run still noted as running while none does was killed.
  static Future<ServiceStopInfo?> lastStop({required bool running}) async {
    try {
      SharedPreferences prefs = await _prefs(reload: true);
      Map<String, dynamic>? run = _readRun(prefs);
      if (run != null && !running) {
        // Right after stopService the task may still be noting its clean
        // stop (on Android it does so in its own engine): give it a moment
        // before calling the run killed.
        for (int i = 0; i < 15 && run != null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          prefs = await _prefs(reload: true);
          run = _readRun(prefs);
        }
        if (run != null) return _killed(run);
      }
      final String? s = prefs.getString(_kLastStop);
      if (s == null) return null;
      return ServiceStopInfo.fromJson(
        Map<String, dynamic>.from(jsonDecode(s) as Map),
      );
    } catch (e) {
      dev.log('foreground_task_everywhere: run journal: $e');
      return null;
    }
  }

  /// The reason in an onDestroy call from the native side: a bool (timeout
  /// or not) from older code, or a map with `isTimeout` and `reason`.
  static (bool, ServiceStopReason) parseDestroy(Object? args) {
    if (args is Map) {
      final bool isTimeout = args['isTimeout'] == true;
      final ServiceStopReason reason =
          ServiceStopReason.fromName(args['reason'] as String?) ??
          (isTimeout ? ServiceStopReason.timeout : ServiceStopReason.stopped);
      return (isTimeout, reason);
    }
    final bool isTimeout = args == true;
    return (
      isTimeout,
      isTimeout ? ServiceStopReason.timeout : ServiceStopReason.stopped,
    );
  }
}
