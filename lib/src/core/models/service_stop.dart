/// Why the last run of the task ended. See
/// [FlutterForegroundTask.getLastStop].
enum ServiceStopReason {
  /// `stopService()` was called, by the app or by the task (on desktop also
  /// the Quit menu item, which stops the service before quitting).
  stopped,

  /// Android ended the service because a service type used up its time
  /// (Android 14: `shortService`; Android 15+: `dataSync` and
  /// `mediaProcessing`, 6 hours in 24).
  timeout,

  /// The app was closed while the service ran: swiped away in the iOS app
  /// switcher, or removed from Android's recent apps with `stopWithTask`.
  /// `onDestroy` ran, with a few seconds at most.
  appTerminated,

  /// The run ended without any of the above, so `onDestroy` did not run: the
  /// process was killed (by the OS for memory, by a phone maker's battery
  /// manager, by "Force stop", by iOS while the app was suspended) or the task
  /// crashed. Work that was in progress has to be resumed or redone.
  killed;

  static ServiceStopReason? fromName(String? name) {
    for (final ServiceStopReason r in values) {
      if (r.name == name) return r;
    }
    return null;
  }
}

/// How and when the last run of the task ended.
class ServiceStopInfo {
  const ServiceStopInfo({
    required this.reason,
    required this.time,
    this.startedAt,
  });

  final ServiceStopReason reason;

  /// When it ended. For [ServiceStopReason.killed] the exact moment is not
  /// known; this is the last time the task was seen running (it is noted at
  /// most every 30 seconds while repeat events run, and at start).
  final DateTime time;

  /// When that run started, if known.
  final DateTime? startedAt;

  Map<String, dynamic> toJson() => {
        'reason': reason.name,
        'time': time.millisecondsSinceEpoch,
        'startedAt': startedAt?.millisecondsSinceEpoch,
      };

  static ServiceStopInfo? fromJson(Map<String, dynamic> json) {
    final ServiceStopReason? reason =
        ServiceStopReason.fromName(json['reason'] as String?);
    final int? time = json['time'] as int?;
    if (reason == null || time == null) return null;
    final int? startedAt = json['startedAt'] as int?;
    return ServiceStopInfo(
      reason: reason,
      time: DateTime.fromMillisecondsSinceEpoch(time),
      startedAt: startedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(startedAt),
    );
  }

  @override
  String toString() =>
      'ServiceStopInfo(${reason.name}, time: $time, startedAt: $startedAt)';
}
