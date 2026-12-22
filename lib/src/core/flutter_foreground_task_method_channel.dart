// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:platform/platform.dart';

import 'flutter_foreground_task_platform_interface.dart';
import 'models/background_capabilities.dart';
import 'models/foreground_service_types.dart';
import 'models/foreground_task_options.dart';
import 'models/notification_button.dart';
import 'models/notification_progress.dart';
import 'models/notification_icon.dart';
import 'models/notification_options.dart';
import 'models/notification_permission.dart';
import 'models/service_options.dart';
import 'models/service_stop.dart';
import 'run_journal.dart';
import 'task_handler.dart';

/// An implementation of [FlutterForegroundTaskPlatform] that uses method channels.
class MethodChannelFlutterForegroundTask extends FlutterForegroundTaskPlatform {
  @visibleForTesting
  final MethodChannel mMDChannel = const MethodChannel(
    'foreground_task_everywhere/methods',
  );

  @visibleForTesting
  final MethodChannel mBGChannel = const MethodChannel(
    'foreground_task_everywhere/background',
  );

  @visibleForTesting
  Platform platform = const LocalPlatform();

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
    final Map<String, dynamic> optionsJson = ServiceStartOptions(
      serviceId: serviceId,
      serviceTypes: serviceTypes,
      androidNotificationOptions: androidNotificationOptions,
      iosNotificationOptions: iosNotificationOptions,
      foregroundTaskOptions: foregroundTaskOptions,
      notificationContentTitle: notificationTitle,
      notificationContentText: notificationText,
      notificationIcon: notificationIcon,
      notificationButtons: notificationButtons,
      notificationInitialRoute: notificationInitialRoute,
      notificationProgress: notificationProgress,
      callback: callback,
    ).toJson(platform);

    await mMDChannel.invokeMethod('startService', optionsJson);
  }

  @override
  Future<void> restartService() async {
    await mMDChannel.invokeMethod('restartService');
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
    final Map<String, dynamic> optionsJson = ServiceUpdateOptions(
      serviceTypes: serviceTypes,
      foregroundTaskOptions: foregroundTaskOptions,
      notificationContentTitle: notificationTitle,
      notificationContentText: notificationText,
      notificationIcon: notificationIcon,
      notificationButtons: notificationButtons,
      notificationInitialRoute: notificationInitialRoute,
      notificationProgress: notificationProgress,
      callback: callback,
    ).toJson(platform);

    await mMDChannel.invokeMethod('updateService', optionsJson);
  }

  @override
  Future<void> stopService() async {
    await mMDChannel.invokeMethod('stopService');
  }

  @override
  Future<bool> get isRunningService async {
    return await mMDChannel.invokeMethod('isRunningService');
  }

  @override
  Future<bool> get attachedActivity async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('attachedActivity');
    }
    return true;
  }

  @override
  void setTaskHandler(TaskHandler handler) {
    // Binding the framework to the flutter engine.
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    // Set the method call handler for the background channel.
    mBGChannel.setMethodCallHandler((call) async {
      await onBackgroundChannel(call, handler);
    });

    mBGChannel.invokeMethod('start');
  }

  @visibleForTesting
  Future<void> onBackgroundChannel(MethodCall call, TaskHandler handler) async {
    final DateTime timestamp = DateTime.timestamp();

    switch (call.method) {
      case 'onStart':
        final TaskStarter starter = TaskStarter.fromIndex(call.arguments);
        await RunJournal.begin();
        await handler.onStart(timestamp, starter);
        break;
      case 'onRepeatEvent':
        unawaited(RunJournal.alive());
        handler.onRepeatEvent(timestamp);
        break;
      case 'onDestroy':
        final (bool isTimeout, ServiceStopReason reason) =
            RunJournal.parseDestroy(call.arguments);
        await RunJournal.end(reason);
        await handler.onDestroy(timestamp, isTimeout);
        break;
      case 'onIOSContinuedProcessingExpired':
        handler.onIOSContinuedProcessingExpired();
        break;
      case 'onServiceTimeout':
        handler.onServiceTimeout(ForegroundServiceTypes(call.arguments as int));
        break;
      case 'onReceiveData':
        dynamic data = call.arguments;
        if (data is List || data is Map || data is Set) {
          try {
            data = jsonDecode(jsonEncode(data));
          } catch (e, s) {
            dev.log('onReceiveData error: $e\n$s');
          }
        }
        handler.onReceiveData(data);
        break;
      case 'onNotificationButtonPressed':
        final String id = call.arguments.toString();
        handler.onNotificationButtonPressed(id);
        break;
      case 'onNotificationDismissed':
        handler.onNotificationDismissed();
        break;
      case 'onNotificationPressed':
        handler.onNotificationPressed();
        break;
    }
  }

  // =================== Communication ===================

  @override
  void sendDataToTask(Object data) {
    mMDChannel.invokeMethod('sendData', data);
  }

  // ====================== Utility ======================

  @override
  void minimizeApp() {
    mMDChannel.invokeMethod('minimizeApp');
  }

  @override
  Future<bool> launchApp([String? route]) async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod<bool>('launchApp', route) ?? false;
    }
    return false;
  }

  @override
  void setOnLockScreenVisibility(bool isVisible) {
    if (platform.isAndroid) {
      mMDChannel.invokeMethod('setOnLockScreenVisibility', isVisible);
    }
  }

  @override
  Future<bool> get isAppOnForeground async {
    return await mMDChannel.invokeMethod('isAppOnForeground');
  }

  @override
  void wakeUpScreen() {
    if (platform.isAndroid) {
      mMDChannel.invokeMethod('wakeUpScreen');
    }
  }

  @override
  Future<bool> get isManufacturerBackgroundSettingsAvailable async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod<bool>(
            'isManufacturerBackgroundSettingsAvailable',
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<bool> openManufacturerBackgroundSettings() async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod<bool>(
            'openManufacturerBackgroundSettings',
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<bool> setAndroidNotificationVisible(bool visible) async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod<bool>(
            'setNotificationVisible',
            visible,
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<bool> get isAndroidNotificationVisible async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod<bool>('isNotificationVisible') ??
          false;
    }
    return false;
  }

  @override
  Future<Map<String, dynamic>> debugAndroidNotificationInfo() async {
    if (!platform.isAndroid) return {};
    final Map<Object?, Object?>? info = await mMDChannel.invokeMethod(
      'debugNotificationInfo',
    );
    return info?.cast<String, dynamic>() ?? {};
  }

  @override
  Future<bool> debugPressAndroidNotificationButton(String id) async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod<bool>(
            'debugPressNotificationButton',
            id,
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<void> setIOSBackgroundRefreshEnabled(bool enabled) async {
    if (platform.isIOS) {
      await mMDChannel.invokeMethod('setIOSBackgroundRefreshEnabled', enabled);
    }
  }

  @override
  Future<bool> get isIOSBackgroundRefreshEnabled async {
    if (platform.isIOS) {
      return await mMDChannel.invokeMethod<bool>(
            'isIOSBackgroundRefreshEnabled',
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<bool> debugSimulateIOSAppRefresh({
    bool afterProcessEnd = false,
  }) async {
    if (platform.isIOS) {
      return await mMDChannel.invokeMethod<bool>(
            'debugSimulateAppRefresh',
            afterProcessEnd,
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<void> debugSimulateIOSTerminate() async {
    if (platform.isIOS) {
      await mMDChannel.invokeMethod('debugSimulateTerminate');
    }
  }

  @override
  Future<String?> startIOSContinuedProcessing({
    required String title,
    required String subtitle,
  }) async {
    if (!platform.isIOS) return 'Continued processing is only on iOS 26+.';
    return mMDChannel.invokeMethod<String>('startIOSContinuedProcessing', {
      'title': title,
      'subtitle': subtitle,
    });
  }

  @override
  Future<void> updateIOSContinuedProcessing({
    double? progress,
    String? title,
    String? subtitle,
  }) async {
    if (platform.isIOS) {
      await mMDChannel.invokeMethod('updateIOSContinuedProcessing', {
        'progress': progress,
        'title': title,
        'subtitle': subtitle,
      });
    }
  }

  @override
  Future<void> stopIOSContinuedProcessing({bool success = true}) async {
    if (platform.isIOS) {
      await mMDChannel.invokeMethod('stopIOSContinuedProcessing', success);
    }
  }

  @override
  Future<String> get iOSContinuedProcessingState async {
    if (!platform.isIOS) return 'unsupported';
    return await mMDChannel.invokeMethod<String>(
          'iOSContinuedProcessingState',
        ) ??
        'unsupported';
  }

  @override
  Future<BackgroundCapabilities> getBackgroundCapabilities() async {
    if (platform.isAndroid) {
      final List<BackgroundLimit> limits = [
        if (!await isIgnoringBatteryOptimizations)
          BackgroundLimit.batteryOptimized,
        if (await isManufacturerBackgroundSettingsAvailable)
          BackgroundLimit.manufacturerMayStop,
      ];
      return BackgroundCapabilities(
        mode: BackgroundMode.continuous,
        limits: limits,
      );
    }
    if (platform.isIOS) {
      final String refresh =
          await mMDChannel.invokeMethod<String>('iOSBackgroundRefreshStatus') ??
          'unknown';
      final bool periodic = refresh == 'available';
      return BackgroundCapabilities(
        mode: periodic ? BackgroundMode.periodic : BackgroundMode.none,
        continuedProcessing: await iOSContinuedProcessingState != 'unsupported',
        limits: [if (!periodic) BackgroundLimit.backgroundRefreshOff],
      );
    }
    return super.getBackgroundCapabilities();
  }

  @override
  Future<bool> get isIgnoringBatteryOptimizations async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('isIgnoringBatteryOptimizations');
    }
    return true;
  }

  @override
  Future<bool> openIgnoreBatteryOptimizationSettings() async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod(
        'openIgnoreBatteryOptimizationSettings',
      );
    }
    return true;
  }

  @override
  Future<bool> requestIgnoreBatteryOptimization() async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('requestIgnoreBatteryOptimization');
    }
    return true;
  }

  @override
  Future<bool> get canDrawOverlays async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('canDrawOverlays');
    }
    return true;
  }

  @override
  Future<bool> openSystemAlertWindowSettings() async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('openSystemAlertWindowSettings');
    }
    return true;
  }

  @override
  Future<NotificationPermission> checkNotificationPermission() async {
    final int result = await mMDChannel.invokeMethod(
      'checkNotificationPermission',
    );
    return NotificationPermission.fromIndex(result);
  }

  @override
  Future<NotificationPermission> requestNotificationPermission() async {
    final int result = await mMDChannel.invokeMethod(
      'requestNotificationPermission',
    );
    return NotificationPermission.fromIndex(result);
  }

  @override
  Future<bool> get canScheduleExactAlarms async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('canScheduleExactAlarms');
    }
    return true;
  }

  @override
  Future<bool> openAlarmsAndRemindersSettings() async {
    if (platform.isAndroid) {
      return await mMDChannel.invokeMethod('openAlarmsAndRemindersSettings');
    }
    return true;
  }
}
