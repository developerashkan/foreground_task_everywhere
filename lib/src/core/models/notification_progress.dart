/// A progress bar in the service's notification (Android).
///
/// Pass it to `startService` or `updateService`; pass
/// [NotificationProgress.none] to `updateService` to remove the bar.
class NotificationProgress {
  /// A bar at [progress] of [max].
  const NotificationProgress({required this.max, required this.progress})
      : indeterminate = false;

  /// A bar that moves without a known end.
  const NotificationProgress.indeterminate()
      : max = 0,
        progress = 0,
        indeterminate = true;

  /// No bar.
  const NotificationProgress.none()
      : max = 0,
        progress = 0,
        indeterminate = false;

  final int max;
  final int progress;
  final bool indeterminate;

  Map<String, dynamic> toJson() => {
        'max': max,
        'progress': progress,
        'indeterminate': indeterminate,
      };

  @override
  bool operator ==(Object other) =>
      other is NotificationProgress &&
      other.max == max &&
      other.progress == progress &&
      other.indeterminate == indeterminate;

  @override
  int get hashCode => Object.hash(max, progress, indeterminate);

  @override
  String toString() => indeterminate
      ? 'NotificationProgress.indeterminate()'
      : 'NotificationProgress($progress/$max)';
}
