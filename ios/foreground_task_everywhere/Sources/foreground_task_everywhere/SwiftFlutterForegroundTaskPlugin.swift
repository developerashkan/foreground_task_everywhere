import Flutter
import UIKit
import BackgroundTasks

public class SwiftFlutterForegroundTaskPlugin: NSObject, FlutterPlugin {
  // ====================== Plugin ======================
  static private(set) var registerPlugins: FlutterPluginRegistrantCallback? = nil
  
  private var notificationPermissionManager: NotificationPermissionManager? = nil
  private var backgroundServiceManager: BackgroundServiceManager? = nil

  private var foregroundChannel: FlutterMethodChannel? = nil
  
  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = SwiftFlutterForegroundTaskPlugin()
    instance.initServices()
    instance.initChannels(registrar.messenger())
    registrar.addApplicationDelegate(instance)
    if #available(iOS 13.0, *) {
      registrar.addSceneDelegate(instance)
    }
  }
  
  @objc public static func setPluginRegistrantCallback(_ callback: @escaping FlutterPluginRegistrantCallback) {
    registerPlugins = callback
  }

  @objc public static func registerAppRefreshForBackgroundLaunch() {
    if #available(iOS 13.0, *) {
      let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
      guard permitted.contains(refreshIdentifier) else { return }
      registerAppRefresh()
    }
  }
  
  public static func addTaskLifecycleListener(_ listener: FlutterForegroundTaskLifecycleListener) {
    BackgroundService.sharedInstance.addTaskLifecycleListener(listener)
  }
  
  public static func removeTaskLifecycleListener(_ listener: FlutterForegroundTaskLifecycleListener) {
    BackgroundService.sharedInstance.removeTaskLifecycleListener(listener)
  }
  
  private func initServices() {
    notificationPermissionManager = NotificationPermissionManager()
    backgroundServiceManager = BackgroundServiceManager()
  }
  
  private func initChannels(_ messenger: FlutterBinaryMessenger) {
    foregroundChannel = FlutterMethodChannel(name: "foreground_task_everywhere/methods", binaryMessenger: messenger)
    foregroundChannel?.setMethodCallHandler(onMethodCall)
  }
  
  private func onMethodCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments
    do {
      switch call.method {
        case "checkNotificationPermission":
          notificationPermissionManager!.checkPermission { permission in
            result(permission.rawValue)
          }
        case "requestNotificationPermission":
          notificationPermissionManager!.requestPermission { permission in
            result(permission.rawValue)
          }
        case "startService":
          try backgroundServiceManager!.start(arguments: args)
          result(true)
        case "restartService":
          try backgroundServiceManager!.restart(arguments: args)
          result(true)
        case "updateService":
          try backgroundServiceManager!.update(arguments: args)
          result(true)
        case "stopService":
          try backgroundServiceManager!.stop()
          result(true)
        // Every call answers: an unanswered call keeps its Future forever.
        case "sendData":
          backgroundServiceManager!.sendData(data: args)
          result(nil)
        case "isRunningService":
          result(backgroundServiceManager!.isRunningService())
        case "minimizeApp":
          UIControl().sendAction(#selector(URLSessionTask.suspend), to: UIApplication.shared, for: nil)
          result(nil)
        case "isAppOnForeground":
          result(UIApplication.shared.applicationState == .active)
        case "setIOSBackgroundRefreshEnabled":
          SwiftFlutterForegroundTaskPlugin.setRefreshEnabled(args as? Bool ?? true)
          result(nil)
        case "isIOSBackgroundRefreshEnabled":
          result(SwiftFlutterForegroundTaskPlugin.isRefreshEnabled)
        case "debugSimulateAppRefresh":
          // For tests: what iOS does on a background refresh, optionally
          // after ending the app's process first.
          if args as? Bool == true {
            BackgroundService.sharedInstance.simulateProcessEnd()
          }
          SwiftFlutterForegroundTaskPlugin.runRefresh { result($0) }
        case "startIOSContinuedProcessing":
          let map = args as? [String: Any] ?? [:]
          let error = ContinuedProcessing.shared.start(
            title: map["title"] as? String ?? "",
            subtitle: map["subtitle"] as? String ?? ""
          ) {
            BackgroundService.sharedInstance.sendTaskEvent("onIOSContinuedProcessingExpired")
          }
          result(error)
        case "updateIOSContinuedProcessing":
          let map = args as? [String: Any] ?? [:]
          ContinuedProcessing.shared.update(
            fraction: map["progress"] as? Double,
            title: map["title"] as? String,
            subtitle: map["subtitle"] as? String
          )
          result(nil)
        case "stopIOSContinuedProcessing":
          ContinuedProcessing.shared.finish(success: args as? Bool ?? true)
          result(nil)
        case "iOSBackgroundRefreshStatus":
          result(SwiftFlutterForegroundTaskPlugin.backgroundRefreshStatus())
        case "iOSContinuedProcessingState":
          result(ContinuedProcessing.isSupported ? ContinuedProcessing.shared.state : "unsupported")
        case "debugSimulateTerminate":
          SwiftFlutterForegroundTaskPlugin.handleTermination()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
      }
    } catch {
      let code = String(describing: error.self)
      let message = error.localizedDescription
      let flutterError = FlutterError(code: code, message: message, details: nil)
      result(flutterError)
    }
  }
  
  // ================== App Lifecycle ===================
  public func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [AnyHashable : Any] = [:]) -> Bool {
    UIApplication.shared.setMinimumBackgroundFetchInterval(UIApplication.backgroundFetchIntervalMinimum)
    // Registering an identifier that is missing from Info.plist crashes, so
    // this checks Info.plist first (it is usually done in +load already).
    SwiftFlutterForegroundTaskPlugin.registerAppRefreshForBackgroundLaunch()
    return true
  }
  
  public func application(_ application: UIApplication, performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) -> Bool {
    completionHandler(.newData)
    return true
  }
  
  public func applicationDidEnterBackground(_ application: UIApplication) {
    if #available(iOS 13.0, *) {
      SwiftFlutterForegroundTaskPlugin.scheduleAppRefresh()
    }
  }
  
  public func applicationWillTerminate(_ application: UIApplication) {
    SwiftFlutterForegroundTaskPlugin.handleTermination()
  }

  /// Gives the task's onDestroy up to 3 seconds to finish before iOS ends
  /// the app.
  ///
  /// flutter_foreground_task slept 5 seconds here. That blocked the main
  /// thread, which Dart's onDestroy needs, so its async work never ran
  /// (upstream #392), and it used up the whole 5 seconds iOS gives the app,
  /// so iOS killed it with 0x8BADF00D (upstream #399). Now the main run loop
  /// keeps working, and this returns as soon as onDestroy has finished.
  static func handleTermination() {
    if !BackgroundService.sharedInstance.isRunningService {
      return
    }
    var finished = false
    BackgroundService.sharedInstance.terminate { finished = true }
    let deadline = Date().addingTimeInterval(3)
    while !finished && Date() < deadline {
      RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
  }

  // ================= Service Delegate =================
  @available(iOS 10.0, *)
  public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                     didReceive response: UNNotificationResponse,
                                     withCompletionHandler completionHandler: @escaping () -> Void) {
    BackgroundService.sharedInstance.userNotificationCenter(center, response, completionHandler)
  }
  
  @available(iOS 10.0, *)
  public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                     willPresent notification: UNNotification,
                                     withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    BackgroundService.sharedInstance.userNotificationCenter(center, notification, completionHandler)
  }
  
  // ============== Background App Refresh ==============
  public static var refreshIdentifier: String = "io.github.developerashkan.foreground_task_everywhere.refresh"
  private static var isBgTaskRegistered: Bool = false

  /// "available" when background app refresh can run the task: the
  /// identifier is in Info.plist, the app has not turned refresh off, and
  /// the user or the device allows it (Settings, Low Power Mode, parental
  /// restrictions). Otherwise why not.
  static func backgroundRefreshStatus() -> String {
    if !isBgTaskRegistered { return "notInInfoPlist" }
    if !isRefreshEnabled { return "disabledByApp" }
    switch UIApplication.shared.backgroundRefreshStatus {
    case .available: return "available"
    case .denied: return "denied"
    case .restricted: return "restricted"
    @unknown default: return "unknown"
    }
  }
  private static let refreshEnabledKey = "foreground_task_everywhere.iosBackgroundRefreshEnabled"

  /// Off for apps that only need the Android service (upstream PR #402).
  static var isRefreshEnabled: Bool {
    return UserDefaults.standard.object(forKey: refreshEnabledKey) as? Bool ?? true
  }

  static func setRefreshEnabled(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: refreshEnabledKey)
    if #available(iOS 13.0, *) {
      if enabled {
        scheduleAppRefresh()
      } else {
        cancelAppRefresh()
      }
    }
  }

  @available(iOS 13.0, *)
  private static func registerAppRefresh() {
    guard !isBgTaskRegistered else { return }
    isBgTaskRegistered = true
    BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshIdentifier, using: nil) { task in
      handleAppRefresh(task: task as! BGAppRefreshTask)
    }
  }
  
  @available(iOS 13.0, *)
  private static func scheduleAppRefresh() {
    // Not declared in Info.plist, or turned off: nothing to schedule.
    guard isBgTaskRegistered, isRefreshEnabled else { return }
    let request = BGAppRefreshTaskRequest(identifier: refreshIdentifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      print("Could not schedule app refresh: \(error)")
    }
  }
  
  @available(iOS 13.0, *)
  private static func cancelAppRefresh() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshIdentifier)
  }
  
  @available(iOS 13.0, *)
  private static func handleAppRefresh(task: BGAppRefreshTask) {
    // Ask for the next refresh first, as Apple recommends.
    scheduleAppRefresh()
    var done = false
    let finish: (Bool) -> Void = { success in
      if done { return }
      done = true
      task.setTaskCompleted(success: success)
    }
    task.expirationHandler = {
      DispatchQueue.main.async { finish(false) }
    }
    DispatchQueue.main.async {
      runRefresh { finish($0) }
    }
  }

  /// Runs the task's onRepeatEvent once (starting the task first if iOS had
  /// ended the app while the service ran), within the 25 seconds iOS allows.
  static func runRefresh(completion: @escaping (Bool) -> Void) {
    var done = false
    let finish: (Bool) -> Void = { success in
      if done { return }
      done = true
      completion(success)
    }
    guard isRefreshEnabled else {
      finish(true)
      return
    }
    BackgroundService.sharedInstance.handleRefresh { finish(true) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { finish(true) }
  }
}

@available(iOS 13.0, *)
extension SwiftFlutterForegroundTaskPlugin: FlutterSceneLifeCycleDelegate {
  public func sceneDidEnterBackground(_ scene: UIScene) {
    SwiftFlutterForegroundTaskPlugin.scheduleAppRefresh()
  }
}
