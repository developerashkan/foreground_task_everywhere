// Public names kept as in flutter_foreground_task for API compatibility.
// ignore_for_file: constant_identifier_names
/// Represents the result of a notification permission request.
enum NotificationPermission {
  /// Notification permission has been granted.
  granted,

  /// Notification permission has been denied.
  denied,

  /// Notification permission has been permanently denied.
  permanently_denied;

  static NotificationPermission fromIndex(int? index) =>
      NotificationPermission.values[index ??
          NotificationPermission.denied.index];
}
