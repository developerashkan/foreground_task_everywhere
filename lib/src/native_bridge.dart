import 'package:flutter/services.dart';

/// Events the native side (tray / menu bar icon, window) sends to Dart.
abstract interface class NativeEvents {
  void onIndicatorPressed();
  void onButtonPressed(String id);
  void onQuitRequested();
}

/// The calls into the native side of the plugin. An interface so that tests
/// can run the whole service logic without a native host.
abstract interface class NativeBridge {
  void setEventHandler(NativeEvents events);

  /// Shows the tray / menu bar icon and turns on close-to-hide, keep-awake
  /// and launch at login as asked.
  Future<void> startIndicator(Map<String, dynamic> args);

  /// Changes the icon's tooltip, menu or settings while it is shown.
  Future<void> updateIndicator(Map<String, dynamic> args);

  /// Removes the icon and turns everything [startIndicator] turned on off.
  Future<void> stopIndicator();

  Future<void> showWindow();
  Future<void> hideWindow();
  Future<bool> isWindowVisible();
  Future<void> quitApp();
  Future<bool> wasLaunchedAtLogin();

  /// For tests: what the native side last showed (system notifications
  /// posted, progress).
  Future<Map<String, dynamic>> debugState();
}

/// The [NativeBridge] used in apps: one MethodChannel to the C++ (Windows)
/// or Swift (macOS) plugin.
class MethodChannelNativeBridge implements NativeBridge {
  MethodChannelNativeBridge([this.channel = const MethodChannel(channelName)]);

  static const String channelName = 'foreground_task_everywhere';

  final MethodChannel channel;

  @override
  void setEventHandler(NativeEvents events) {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onIndicatorPressed':
          events.onIndicatorPressed();
        case 'onButtonPressed':
          events.onButtonPressed(call.arguments.toString());
        case 'onQuitRequested':
          events.onQuitRequested();
      }
      return null;
    });
  }

  @override
  Future<void> startIndicator(Map<String, dynamic> args) =>
      channel.invokeMethod<void>('startIndicator', args);

  @override
  Future<void> updateIndicator(Map<String, dynamic> args) =>
      channel.invokeMethod<void>('updateIndicator', args);

  @override
  Future<void> stopIndicator() => channel.invokeMethod<void>('stopIndicator');

  @override
  Future<void> showWindow() => channel.invokeMethod<void>('showWindow');

  @override
  Future<void> hideWindow() => channel.invokeMethod<void>('hideWindow');

  @override
  Future<bool> isWindowVisible() async =>
      await channel.invokeMethod<bool>('isWindowVisible') ?? false;

  @override
  Future<void> quitApp() => channel.invokeMethod<void>('quitApp');

  @override
  Future<bool> wasLaunchedAtLogin() async =>
      await channel.invokeMethod<bool>('wasLaunchedAtLogin') ?? false;

  @override
  Future<Map<String, dynamic>> debugState() async {
    final Map<Object?, Object?>? state = await channel.invokeMethod(
      'debugState',
    );
    return state?.cast<String, dynamic>() ?? {};
  }
}
