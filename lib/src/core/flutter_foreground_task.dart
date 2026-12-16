import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'flutter_foreground_task_platform_interface.dart';
import 'errors/service_already_started_exception.dart';
import 'errors/service_not_initialized_exception.dart';
import 'errors/service_not_started_exception.dart';
import 'errors/service_timeout_exception.dart';
import 'models/background_capabilities.dart';
import 'models/foreground_service_types.dart';
import 'models/service_stop.dart';
import 'run_journal.dart';
import 'models/foreground_task_options.dart';
import 'models/notification_button.dart';
import 'models/notification_progress.dart';
import 'models/notification_icon.dart';
import 'models/notification_options.dart';
import 'models/notification_permission.dart';
import 'models/service_request_result.dart';
import 'task_handler.dart';
import 'utils/utility.dart';

export 'errors/service_already_started_exception.dart';
export 'errors/service_not_initialized_exception.dart';
export 'errors/service_not_started_exception.dart';
export 'errors/service_timeout_exception.dart';
export 'models/background_capabilities.dart';
export 'models/foreground_service_types.dart';
export 'models/service_stop.dart';
export 'models/foreground_task_event_action.dart';
export 'models/foreground_task_options.dart';
export 'models/notification_button.dart';
export 'models/notification_channel_importance.dart';
export 'models/notification_icon.dart';
export 'models/notification_options.dart';
export 'models/notification_permission.dart';
export 'models/notification_priority.dart';
export 'models/notification_progress.dart';
export 'models/notification_visibility.dart';
export 'models/service_request_result.dart';
export 'ui/with_foreground_task.dart';
export 'task_handler.dart';

const String _kPortName = 'foreground_task_everywhere/isolateComPort';
const String _kPrefsKeyPrefix = 'com.pravera.flutter_foreground_task.prefs.';

typedef DataCallback = void Function(Object data);

/// A class that implements foreground task and provides useful utilities.
class FlutterForegroundTask {
  // ====================== Service ======================

  @visibleForTesting
  static AndroidNotificationOptions? androidNotificationOptions;

  @visibleForTesting
  static IOSNotificationOptions? iosNotificationOptions;

  @visibleForTesting
  static ForegroundTaskOptions? foregroundTaskOptions;

  @visibleForTesting
  static bool isInitialized = false;

  @visibleForTesting
  static bool skipServiceResponseCheck = false;

  // platform instance: MethodChannelFlutterForegroundTask
  static FlutterForegroundTaskPlatform get _platform =>
      FlutterForegroundTaskPlatform.instance;

  /// Resets class's static values to allow for testing of service flow.
  @visibleForTesting
  static void resetStatic() {
    androidNotificationOptions = null;
    iosNotificationOptions = null;
    foregroundTaskOptions = null;
    isInitialized = false;
    skipServiceResponseCheck = false;

    receivePort?.close();
    receivePort = null;
    streamSubscription?.cancel();
    streamSubscription = null;
    dataCallbacks.clear();
  }

  /// Initialize the [FlutterForegroundTask].
  static void init({
    required AndroidNotificationOptions androidNotificationOptions,
    required IOSNotificationOptions iosNotificationOptions,
    required ForegroundTaskOptions foregroundTaskOptions,
  }) {
    FlutterForegroundTask.androidNotificationOptions =
        androidNotificationOptions;
    FlutterForegroundTask.iosNotificationOptions = iosNotificationOptions;
    FlutterForegroundTask.foregroundTaskOptions = foregroundTaskOptions;
    FlutterForegroundTask.isInitialized = true;
  }

  /// Start the foreground service.
  static Future<ServiceRequestResult> startService({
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
    try {
      if (!isInitialized) {
        throw ServiceNotInitializedException();
      }

      if (await isRunningService) {
        throw ServiceAlreadyStartedException();
      }

      await _platform.startService(
        androidNotificationOptions: androidNotificationOptions!,
        iosNotificationOptions: iosNotificationOptions!,
        foregroundTaskOptions: foregroundTaskOptions!,
        serviceId: serviceId,
        serviceTypes: serviceTypes,
        notificationTitle: notificationTitle,
        notificationText: notificationText,
        notificationIcon: notificationIcon,
        notificationButtons: notificationButtons,
        notificationInitialRoute: notificationInitialRoute,
        notificationProgress: notificationProgress,
        callback: callback,
      );

      if (!skipServiceResponseCheck) {
        await checkServiceStateChange(target: true);
      }

      return const ServiceRequestSuccess();
    } catch (error) {
      return ServiceRequestFailure(error: error);
    }
  }

  /// Restart the foreground service.
  static Future<ServiceRequestResult> restartService() async {
    try {
      if (!(await isRunningService)) {
        throw ServiceNotStartedException();
      }

      await _platform.restartService();

      return const ServiceRequestSuccess();
    } catch (error) {
      return ServiceRequestFailure(error: error);
    }
  }

  /// Update the foreground service.
  static Future<ServiceRequestResult> updateService({
    ForegroundTaskOptions? foregroundTaskOptions,
    String? notificationTitle,
    String? notificationText,
    NotificationIcon? notificationIcon,
    List<NotificationButton>? notificationButtons,
    String? notificationInitialRoute,
    NotificationProgress? notificationProgress,
    Function? callback,

    /// Android: switches the running service to these types without
    /// stopping it, e.g. from `dataSync` to `connectedDevice` before the
    /// Android 15 time limit. Types whose permissions are missing are left out.
    List<ForegroundServiceTypes>? serviceTypes,
  }) async {
    try {
      if (!(await isRunningService)) {
        throw ServiceNotStartedException();
      }

      await _platform.updateService(
        foregroundTaskOptions: foregroundTaskOptions,
        notificationText: notificationText,
        notificationTitle: notificationTitle,
        notificationIcon: notificationIcon,
        notificationButtons: notificationButtons,
        notificationInitialRoute: notificationInitialRoute,
        notificationProgress: notificationProgress,
        callback: callback,
        serviceTypes: serviceTypes,
      );

      return const ServiceRequestSuccess();
    } catch (error) {
      return ServiceRequestFailure(error: error);
    }
  }

  /// Stop the foreground service.
  static Future<ServiceRequestResult> stopService() async {
    try {
      if (!(await isRunningService)) {
        throw ServiceNotStartedException();
      }

      await _platform.stopService();

      if (!skipServiceResponseCheck) {
        await checkServiceStateChange(target: false);
      }

      return const ServiceRequestSuccess();
    } catch (error) {
      return ServiceRequestFailure(error: error);
    }
  }

  @visibleForTesting
  static Future<void> checkServiceStateChange({required bool target}) async {
    // official doc: Once the service has been created, the service must call its startForeground() method within 5 seconds.
    // ref: https://developer.android.com/guide/components/services#StartingAService
    final bool isCompleted = await Utility.instance.completedWithinDeadline(
      deadline: const Duration(seconds: 5),
      future: () async {
        return target == await isRunningService;
      },
    );

    if (!isCompleted) {
      throw ServiceTimeoutException();
    }
  }

  /// Returns whether the foreground service is running.
  static Future<bool> get isRunningService => _platform.isRunningService;

  /// How the last run of the task ended, or null if no run has ended yet
  /// (or the app never ran a task with a callback).
  ///
  /// Use it at start, in the app or in [TaskHandler.onStart], to decide what
  /// to do with work that was in progress: after [ServiceStopReason.killed],
  /// `onDestroy` did not run, so resume from the last checkpoint the task
  /// saved (and make the work safe to repeat) instead of starting over.
  ///
  /// Only runs that have a task callback are noted. When a run is still
  /// noted while no service runs, this waits up to 1.5 s for the task to
  /// finish noting a clean stop (right after [stopService]) before it calls
  /// the run killed.
  static Future<ServiceStopInfo?> getLastStop() async {
    bool running = false;
    try {
      running = await isRunningService;
    } catch (_) {}
    return RunJournal.lastStop(running: running);
  }

  /// What background work this device allows now: whether the task runs
  /// without a break (Android, desktop), now and then (iOS background
  /// refresh) or only while the app is open, and what can stop or delay it
  /// here (battery optimization, a phone maker's battery manager, background
  /// refresh turned off).
  ///
  /// Use it to tell the user what to change, or to plan for less, instead of
  /// assuming every platform works like an Android foreground service.
  static Future<BackgroundCapabilities> getBackgroundCapabilities() =>
      _platform.getBackgroundCapabilities();

  /// Set up the task handler and start the foreground task.
  ///
  /// It must always be called from a top-level function, otherwise foreground task will not work.
  static void setTaskHandler(TaskHandler handler) =>
      _platform.setTaskHandler(handler);

  // =================== Communication ===================

  @visibleForTesting
  static ReceivePort? receivePort;

  @visibleForTesting
  static StreamSubscription? streamSubscription;

  @visibleForTesting
  static final List<DataCallback> dataCallbacks = [];

  /// Initialize port for communication between TaskHandler and UI.
  static void initCommunicationPort() {
    // The web has one isolate: sendDataToMain calls the callbacks directly.
    if (kIsWeb) return;
    final ReceivePort newReceivePort = ReceivePort();
    final SendPort newSendPort = newReceivePort.sendPort;

    IsolateNameServer.removePortNameMapping(_kPortName);
    if (IsolateNameServer.registerPortWithName(newSendPort, _kPortName)) {
      streamSubscription?.cancel();
      receivePort?.close();

      receivePort = newReceivePort;
      streamSubscription = receivePort?.listen((data) {
        for (final DataCallback callback in dataCallbacks.toList()) {
          callback.call(data);
        }
      });
    }
  }

  /// Add a callback to receive data sent from the [TaskHandler].
  static void addTaskDataCallback(DataCallback callback) {
    if (!dataCallbacks.contains(callback)) {
      dataCallbacks.add(callback);
    }
  }

  /// Remove a callback to receive data sent from the [TaskHandler].
  static void removeTaskDataCallback(DataCallback callback) {
    dataCallbacks.remove(callback);
  }

  /// Send data to [TaskHandler].
  static void sendDataToTask(Object data) => _platform.sendDataToTask(data);

  /// Send data to the main isolate.
  ///
  /// Returns false when nothing listens: the UI has not called
  /// [initCommunicationPort], or it has been closed. flutter_foreground_task
  /// dropped such data without telling (idea of upstream PR #403).
  static bool sendDataToMain(Object data) {
    if (kIsWeb) {
      if (dataCallbacks.isEmpty) return false;
      for (final DataCallback callback in dataCallbacks.toList()) {
        callback.call(data);
      }
      return true;
    }
    final SendPort? sendPort = IsolateNameServer.lookupPortByName(_kPortName);
    if (sendPort == null) return false;
    sendPort.send(data);
    return true;
  }

  // ====================== Storage ======================

  /// Get the stored data with [key].
  static Future<T?> getData<T>({required String key}) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final Object? data = prefs.get(_kPrefsKeyPrefix + key);

    return (data is T) ? data : null;
  }

  /// Get all stored data.
  static Future<Map<String, Object>> getAllData() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final Map<String, Object> dataList = {};
    for (final String prefsKey in prefs.getKeys()) {
      if (prefsKey.contains(_kPrefsKeyPrefix)) {
        final Object? data = prefs.get(prefsKey);
        if (data != null) {
          final String originKey = prefsKey.replaceAll(_kPrefsKeyPrefix, '');
          dataList[originKey] = data;
        }
      }
    }

    return dataList;
  }

  /// Save data with [key].
  static Future<bool> saveData({
    required String key,
    required Object value,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final String prefsKey = _kPrefsKeyPrefix + key;
    if (value is int) {
      return prefs.setInt(prefsKey, value);
    } else if (value is double) {
      return prefs.setDouble(prefsKey, value);
    } else if (value is String) {
      return prefs.setString(prefsKey, value);
    } else if (value is bool) {
      return prefs.setBool(prefsKey, value);
    } else {
      return false;
    }
  }

  /// Remove data with [key].
  static Future<bool> removeData({required String key}) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    return prefs.remove(_kPrefsKeyPrefix + key);
  }

  /// Clears all stored data.
  static Future<bool> clearAllData() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    for (final String prefsKey in prefs.getKeys()) {
      if (prefsKey.contains(_kPrefsKeyPrefix)) {
        await prefs.remove(prefsKey);
      }
    }

    return true;
  }

  // ====================== Utility ======================

  /// Minimize the app to the background.
  static void minimizeApp() => _platform.minimizeApp();

  /// Launch the app at [route] if it is not running otherwise open it.
  ///
  /// It is also possible to pass a route to this function but the route will only
  /// be loaded if the app is not already running.
  ///
  /// Android 10+ does not let an app open itself from the background unless
  /// the user allowed "Display over other apps" (`openSystemAlertWindowSettings()`).
  /// Without it, flutter_foreground_task did nothing (upstream #301); now a
  /// "tap to open" notification is shown instead (full screen when the app may
  /// use full-screen intents). Returns true when the app was opened, false
  /// when that notification was shown instead.
  static Future<bool> launchApp([String? route]) => _platform.launchApp(route);

  /// Toggles lockScreen visibility.
  static void setOnLockScreenVisibility(bool isVisible) =>
      _platform.setOnLockScreenVisibility(isVisible);

  /// Returns whether the app is in the foreground.
  static Future<bool> get isAppOnForeground => _platform.isAppOnForeground;

  /// Wake up the screen of a device that is turned off.
  ///
  /// Android: the screen is kept on for 3 seconds; flutter_foreground_task
  /// released its wake lock at once, which phones such as HyperOS ignored
  /// (upstream #317).
  static void wakeUpScreen() => _platform.wakeUpScreen();

  /// Android: whether this phone has a manufacturer screen where the user
  /// lets the app start by itself and keep running in the background
  /// ("Autostart" on Xiaomi, "App launch" on Huawei, "Sleeping apps" on
  /// Samsung, and so on). Those manufacturers kill background apps, foreground
  /// services included, unless the user allows the app there.
  static Future<bool> get isManufacturerBackgroundSettingsAvailable =>
      _platform.isManufacturerBackgroundSettingsAvailable;

  /// Android: opens the screen of [isManufacturerBackgroundSettingsAvailable].
  /// Returns false if this phone has none (stock Android, Pixel) or it would
  /// not open. Explain to the user what to switch on before calling it.
  static Future<bool> openManufacturerBackgroundSettings() =>
      _platform.openManufacturerBackgroundSettings();

  /// Android: hides or shows the service's notification while it runs.
  ///
  /// Hidden, the service is no longer a foreground service: it keeps
  /// running as an ordinary background service, which lives about as long
  /// as the app (Android stops it soon after the app leaves the screen). Shown
  /// again, it is a foreground service again; Android only allows that while
  /// the app is on screen, so this returns false otherwise. Returns whether
  /// the notification is now as asked. `restartService` and a restart by
  /// Android show it again. Other platforms: false.
  static Future<bool> setAndroidNotificationVisible(bool visible) =>
      _platform.setAndroidNotificationVisible(visible);

  /// Android: whether the service runs with its notification (in the
  /// foreground). False when it does not run, or on other platforms.
  static Future<bool> get isAndroidNotificationVisible =>
      _platform.isAndroidNotificationVisible;

  /// Android, for tests: the state of the service's notification and channel.
  @visibleForTesting
  static Future<Map<String, dynamic>> debugAndroidNotificationInfo() =>
      _platform.debugAndroidNotificationInfo();

  /// Android, for tests: sends the PendingIntent of the notification button
  /// [id] the way the system does when the user taps it.
  @visibleForTesting
  static Future<bool> debugPressAndroidNotificationButton(String id) =>
      _platform.debugPressAndroidNotificationButton(id);

  /// iOS: turns the background app refresh of this package on or off.
  ///
  /// On (the default), iOS wakes the app now and then (about every 15
  /// minutes at best, as iOS decides) and the task's onRepeatEvent runs once.
  /// If iOS had ended the app while the service ran, the task is started
  /// again first, with TaskStarter.system. Turn it off if the app only needs
  /// the Android service. The setting is kept across launches. Refresh also
  /// needs the identifier in Info.plist; without it, nothing is scheduled.
  static Future<void> setIOSBackgroundRefreshEnabled(bool enabled) =>
      _platform.setIOSBackgroundRefreshEnabled(enabled);

  /// iOS: whether [setIOSBackgroundRefreshEnabled] is on. False elsewhere.
  static Future<bool> get isIOSBackgroundRefreshEnabled =>
      _platform.isIOSBackgroundRefreshEnabled;

  /// iOS 26+: asks iOS to keep the app running in the background, like an
  /// Android foreground service, for work the user just started (an export,
  /// an upload, a long sync). iOS shows [title] and [subtitle] with a
  /// progress bar in a system banner; report progress with
  /// [updateIOSContinuedProcessing] and call [stopIOSContinuedProcessing]
  /// when the work is done. iOS may still end it early; the task's
  /// onIOSContinuedProcessingExpired then runs. It ends by itself when the
  /// service stops.
  ///
  /// Call it while the app is on screen, right after the user's action.
  /// Needs `<bundle id>.foreground_task_everywhere.continued.*` in
  /// BGTaskSchedulerPermittedIdentifiers. Returns null when iOS accepted the
  /// request, or why it did not (older iOS, missing Info.plist entry, ...).
  static Future<String?> startIOSContinuedProcessing(
          {required String title, required String subtitle}) =>
      _platform.startIOSContinuedProcessing(title: title, subtitle: subtitle);

  /// iOS 26+: [progress] from 0 to 1, and an optional new title or subtitle
  /// for the banner. Can be called from the TaskHandler.
  static Future<void> updateIOSContinuedProcessing(
          {double? progress, String? title, String? subtitle}) =>
      _platform.updateIOSContinuedProcessing(
          progress: progress, title: title, subtitle: subtitle);

  /// iOS 26+: tells iOS the work is done (or failed, with [success] false).
  static Future<void> stopIOSContinuedProcessing({bool success = true}) =>
      _platform.stopIOSContinuedProcessing(success: success);

  /// iOS 26+: "unsupported" (older iOS, not iOS, or no Info.plist entry),
  /// "idle", "pending" (asked, iOS has not started it yet), "running",
  /// "expired" or "finished".
  static Future<String> get iOSContinuedProcessingState =>
      _platform.iOSContinuedProcessingState;

  /// iOS, for tests: does what iOS does on a background refresh. With
  /// [afterProcessEnd], first forgets the running task, as if iOS had ended
  /// the app. Returns once onRepeatEvent has run.
  @visibleForTesting
  static Future<bool> debugSimulateIOSAppRefresh({bool afterProcessEnd = false}) =>
      _platform.debugSimulateIOSAppRefresh(afterProcessEnd: afterProcessEnd);

  /// iOS, for tests: does what the app does when iOS ends it while the
  /// service runs. Returns once onDestroy has finished (at most 3 s).
  @visibleForTesting
  static Future<void> debugSimulateIOSTerminate() =>
      _platform.debugSimulateIOSTerminate();

  /// Returns whether the app has been excluded from battery optimization.
  static Future<bool> get isIgnoringBatteryOptimizations =>
      _platform.isIgnoringBatteryOptimizations;

  /// Open the settings page where you can set ignore battery optimization.
  static Future<bool> openIgnoreBatteryOptimizationSettings() =>
      _platform.openIgnoreBatteryOptimizationSettings();

  /// Request to ignore battery optimization.
  ///
  /// This function requires the "android.permission.REQUEST\_IGNORE\_BATTERY\_OPTIMIZATIONS" permission.
  static Future<bool> requestIgnoreBatteryOptimization() =>
      _platform.requestIgnoreBatteryOptimization();

  /// Returns whether the "android.permission.SYSTEM\_ALERT\_WINDOW" permission is granted.
  static Future<bool> get canDrawOverlays => _platform.canDrawOverlays;

  /// Open the settings page where you can allow/deny the "android.permission.SYSTEM\_ALERT\_WINDOW" permission.
  static Future<bool> openSystemAlertWindowSettings() =>
      _platform.openSystemAlertWindowSettings();

  /// Returns notification permission status.
  static Future<NotificationPermission> checkNotificationPermission() =>
      _platform.checkNotificationPermission();

  /// Request notification permission.
  static Future<NotificationPermission> requestNotificationPermission() =>
      _platform.requestNotificationPermission();

  /// Returns whether the "android.permission.SCHEDULE\_EXACT\_ALARM" permission is granted.
  static Future<bool> get canScheduleExactAlarms =>
      _platform.canScheduleExactAlarms;

  /// Open the alarms & reminders settings page.
  ///
  /// Use this utility only if you provide services that require long-term survival,
  /// such as exact alarm service, healthcare service, or Bluetooth communication.
  ///
  /// This utility requires the "android.permission.SCHEDULE\_EXACT\_ALARM" permission.
  /// Using this permission may make app distribution difficult due to Google policy.
  static Future<bool> openAlarmsAndRemindersSettings() =>
      _platform.openAlarmsAndRemindersSettings();
}
