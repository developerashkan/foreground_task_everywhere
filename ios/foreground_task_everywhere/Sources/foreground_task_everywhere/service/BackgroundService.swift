//
//  BackgroundService.swift
//  foreground_task_everywhere
//
//  Created by WOO JIN HWANG on 2021/08/11.
//

import Flutter
import Foundation
import UserNotifications

private let NOTIFICATION_ID = "foreground_task_everywhere/notification"
private let NOTIFICATION_CATEGORY_ID = "foreground_task_everywhere/notification_category"

private let ACTION_RECEIVE_DATA = "onReceiveData"
private let ACTION_NOTIFICATION_BUTTON_PRESSED = "onNotificationButtonPressed"
private let ACTION_NOTIFICATION_PRESSED = "onNotificationPressed"
private let ACTION_NOTIFICATION_DISMISSED = "onNotificationDismissed"

@available(iOS 10.0, *)
class BackgroundService: NSObject {
  static let sharedInstance = BackgroundService()
  
  private(set) var isRunningService: Bool = false
  
  private var foregroundTask: ForegroundTask? = nil
  private var taskLifecycleListeners = ForegroundTaskLifecycleListeners()
  
  func sendData(data: Any?) {
    if isRunningService {
      foregroundTask?.invokeMethod(ACTION_RECEIVE_DATA, arguments: data)
    }
  }
  
  func sendTaskEvent(_ method: String) {
    if isRunningService {
      foregroundTask?.invokeMethod(method, arguments: nil)
    }
  }

  func addTaskLifecycleListener(_ listener: FlutterForegroundTaskLifecycleListener) {
    taskLifecycleListeners.addListener(listener)
  }
  
  func removeTaskLifecycleListener(_ listener: FlutterForegroundTaskLifecycleListener) {
    taskLifecycleListeners.removeListener(listener)
  }
  
  private let notificationCenter: UNUserNotificationCenter
  private let notificationPermissionManager: NotificationPermissionManager
  private var canReceiveNotificationResponse: Bool = false

  private var backgroundServiceStatus: BackgroundServiceStatus
  private var notificationOptions: NotificationOptions
  private var notificationContent: NotificationContent
  private var prevForegroundTaskOptions: ForegroundTaskOptions?
  private var currForegroundTaskOptions: ForegroundTaskOptions
  private var prevForegroundTaskData: ForegroundTaskData?
  private var currForegroundTaskData: ForegroundTaskData
  
  override init() {
    notificationCenter = UNUserNotificationCenter.current()
    notificationPermissionManager = NotificationPermissionManager()
    backgroundServiceStatus = BackgroundServiceStatus.getData()
    notificationOptions = NotificationOptions.getData()
    notificationContent = NotificationContent.getData()
    currForegroundTaskOptions = ForegroundTaskOptions.getData()
    currForegroundTaskData = ForegroundTaskData.getData()
    super.init()
  }
  
  func run() {
    backgroundServiceStatus = BackgroundServiceStatus.getData()
    notificationOptions = NotificationOptions.getData()
    notificationContent = NotificationContent.getData()
    prevForegroundTaskOptions = currForegroundTaskOptions
    currForegroundTaskOptions = ForegroundTaskOptions.getData()
    prevForegroundTaskData = currForegroundTaskData
    currForegroundTaskData = ForegroundTaskData.getData()

    switch backgroundServiceStatus.action {
      case .API_START, .API_RESTART, .SYSTEM_REFRESH:
        requestNotification()
        createForegroundTask()
        isRunningService = true
        break
      case .API_UPDATE:
        requestNotification()
        let prevCallbackHandle = prevForegroundTaskData?.callbackHandle
        let currCallbackHandle = currForegroundTaskData.callbackHandle
        if prevCallbackHandle != currCallbackHandle {
          createForegroundTask()
        } else {
          let prevEventAction = prevForegroundTaskOptions?.eventAction
          let currEventAction = currForegroundTaskOptions.eventAction
          if prevEventAction != currEventAction {
            updateForegroundTask()
          }
        }
        break
      case .API_STOP, .APP_TERMINATE:
        ContinuedProcessing.shared.finish(success: true)
        destroyForegroundTask()
        removeAllNotification()
        isRunningService = false
        break
    }
  }
  
  func userNotificationCenter(_ center: UNUserNotificationCenter, 
                              _ response: UNNotificationResponse,
                              _ completionHandler: @escaping () -> Void) {
    // If it is not a notification requested by this plugin, the processing below is ignored.
    if response.notification.request.identifier != NOTIFICATION_ID { return }
    
    // Prevents duplicate processing due to the `registrar.addApplicationDelegate`.
    if !canReceiveNotificationResponse { return }
    canReceiveNotificationResponse = false
    
    let actionId = response.actionIdentifier
    if notificationContent.buttons.contains(where: { $0.id == actionId }) {
      foregroundTask?.invokeMethod(ACTION_NOTIFICATION_BUTTON_PRESSED, arguments: actionId)
    } else if actionId == UNNotificationDefaultActionIdentifier {
      foregroundTask?.invokeMethod(ACTION_NOTIFICATION_PRESSED, arguments: nil)
    } else if actionId == UNNotificationDismissActionIdentifier {
      foregroundTask?.invokeMethod(ACTION_NOTIFICATION_DISMISSED, arguments: nil)
    }
    
    completionHandler()
  }
  
  func userNotificationCenter(_ center: UNUserNotificationCenter, 
                              _ notification: UNNotification,
                              _ completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    // If it is not a notification requested by this plugin, the processing below is ignored.
    if notification.request.identifier != NOTIFICATION_ID { return }
    
    if notificationOptions.playSound {
      completionHandler([.alert, .sound])
    } else {
      completionHandler([.alert])
    }
    
    // Prevents duplicate processing due to the `registrar.addApplicationDelegate`.
    canReceiveNotificationResponse = true
  }
  
  private func setNotificationActions() {
    var actions: [UNNotificationAction] = []
    for button in notificationContent.buttons {
      let action = UNNotificationAction(identifier: button.id, title: button.text)
      actions.append(action)
    }
    
    let category = UNNotificationCategory(
      identifier: NOTIFICATION_CATEGORY_ID,
      actions: actions,
      intentIdentifiers: [],
      options: .customDismissAction
    )
    
    notificationCenter.setNotificationCategories([category])
  }
  
  private func requestNotification() {
    if !notificationOptions.showNotification {
      return
    }
    
    notificationPermissionManager.checkPermission { permission in
      if permission == NotificationPermission.DENIED {
        return
      }
      
      let content = UNMutableNotificationContent()
      content.title = self.notificationContent.title
      content.body = self.notificationContent.text
      content.categoryIdentifier = NOTIFICATION_CATEGORY_ID
      if self.notificationOptions.playSound {
        content.sound = .default
      }
      self.setNotificationActions()
      
      let request = UNNotificationRequest(identifier: NOTIFICATION_ID, content: content, trigger: nil)
      self.notificationCenter.add(request, withCompletionHandler: nil)
    }
  }
  
  private func removeAllNotification() {
    notificationCenter.removePendingNotificationRequests(withIdentifiers: [NOTIFICATION_ID])
    notificationCenter.removeDeliveredNotifications(withIdentifiers: [NOTIFICATION_ID])
  }
  
  private func createForegroundTask() {
    destroyForegroundTask()
    
    foregroundTask = ForegroundTask(
      serviceStatus: backgroundServiceStatus,
      taskData: currForegroundTaskData,
      taskEventAction: currForegroundTaskOptions.eventAction,
      taskLifecycleListener: taskLifecycleListeners
    )
  }
  
  private func updateForegroundTask() {
    foregroundTask?.update(taskEventAction: currForegroundTaskOptions.eventAction)
  }
  
  /// The app is about to be terminated: destroys the task and calls
  /// [completion] when its onDestroy has finished (or after 5 s).
  func terminate(completion: @escaping () -> Void) {
    BackgroundServiceStatus.setData(action: .APP_TERMINATE)
    backgroundServiceStatus = BackgroundServiceStatus.getData()
    let task = foregroundTask
    foregroundTask = nil
    removeAllNotification()
    isRunningService = false
    ContinuedProcessing.shared.finish(success: false)
    if let task = task {
      task.destroy(reason: "appTerminated", completion: completion)
    } else {
      completion()
    }
  }

  /// Background app refresh: runs the task's onRepeatEvent once and calls
  /// [completion] when it has run.
  ///
  /// flutter_foreground_task only waited 25 seconds here, so nothing ran when
  /// iOS had ended the app before waking it (upstream issue #374). Now, if
  /// the service was running when iOS ended the app, the task is started
  /// again (TaskStarter.system) before its onRepeatEvent runs.
  func handleRefresh(completion: @escaping () -> Void) {
    if isRunningService, let task = foregroundTask {
      task.whenStarted { task.runRepeatEventOnce(completion: completion) }
      return
    }
    let saved = BackgroundServiceStatus.getData().action
    guard saved == .API_START || saved == .API_RESTART || saved == .API_UPDATE else {
      completion()
      return
    }
    notificationOptions = NotificationOptions.getData()
    notificationContent = NotificationContent.getData()
    currForegroundTaskOptions = ForegroundTaskOptions.getData()
    currForegroundTaskData = ForegroundTaskData.getData()
    backgroundServiceStatus = BackgroundServiceStatus(action: .SYSTEM_REFRESH)
    createForegroundTask()
    isRunningService = true
    guard let task = foregroundTask else {
      completion()
      return
    }
    task.whenStarted { task.runRepeatEventOnce(completion: completion) }
  }

  /// For tests: forgets the running task the way a process end would,
  /// without changing the stored state.
  func simulateProcessEnd() {
    destroyForegroundTask()
    isRunningService = false
  }

  private func destroyForegroundTask() {
    foregroundTask?.destroy()
    foregroundTask = nil
  }
}
