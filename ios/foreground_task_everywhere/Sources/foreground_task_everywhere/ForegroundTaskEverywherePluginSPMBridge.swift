#if SWIFT_PACKAGE

import Flutter

@objc(ForegroundTaskEverywherePlugin)
public class ForegroundTaskEverywherePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    SwiftFlutterForegroundTaskPlugin.register(with: registrar)
  }

  public static func setPluginRegistrantCallback(
    _ callback: @escaping FlutterPluginRegistrantCallback
  ) {
    SwiftFlutterForegroundTaskPlugin.setPluginRegistrantCallback(callback)
  }
}

@_cdecl("foreground_task_everywhere_register_app_refresh")
public func foreground_task_everywhere_register_app_refresh() {
  SwiftFlutterForegroundTaskPlugin.registerAppRefreshForBackgroundLaunch()
}

#endif