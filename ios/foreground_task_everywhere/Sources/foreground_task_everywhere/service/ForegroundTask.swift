//
//  ForegroundTask.swift
//  foreground_task_everywhere
//
//  Created by Woo Jin Hwang on 9/24/24.
//

import Foundation
import Flutter

private let BG_ISOLATE_NAME = "foreground_task_everywhere/backgroundIsolate"
private let BG_CHANNEL_NAME = "foreground_task_everywhere/background"

private let ACTION_TASK_START = "onStart"
private let ACTION_TASK_REPEAT_EVENT = "onRepeatEvent"
private let ACTION_TASK_DESTROY = "onDestroy"

class ForegroundTask {
  private let serviceStatus: BackgroundServiceStatus
  private let taskData: ForegroundTaskData
  private var taskEventAction: ForegroundTaskEventAction
  private let taskLifecycleListener: FlutterForegroundTaskLifecycleListener
  
  private var flutterEngine: FlutterEngine? = nil
  private var backgroundChannel: FlutterMethodChannel? = nil
  private var repeatTask: Timer? = nil
  private var isDestroyed: Bool = false
  private var isStarted: Bool = false
  private var startedCallbacks: [() -> Void] = []
  
  init(
    serviceStatus: BackgroundServiceStatus,
    taskData: ForegroundTaskData,
    taskEventAction: ForegroundTaskEventAction,
    taskLifecycleListener: FlutterForegroundTaskLifecycleListener
  ) {
    self.serviceStatus = serviceStatus
    self.taskData = taskData
    self.taskEventAction = taskEventAction
    self.taskLifecycleListener = taskLifecycleListener
    initialize()
  }
  
  private func initialize() {
    guard let registerPlugins = SwiftFlutterForegroundTaskPlugin.registerPlugins else {
      print("Please register the registerPlugins function using the SwiftFlutterForegroundTaskPlugin.setPluginRegistrantCallback.")
      return
    }
    
    guard let callbackHandle = taskData.callbackHandle else {
      // no callback -> Unlike Android, the flutter engine does not start.
      return
    }
    
    // lookup callback
    let callbackInfo = FlutterCallbackCache.lookupCallbackInformation(callbackHandle)
    guard let entrypoint = callbackInfo?.callbackName else {
      print("Entrypoint not found in callback information.")
      return
    }
    guard let libraryURI = callbackInfo?.callbackLibraryPath else {
      print("LibraryURI not found in callback information.")
      return
    }
    
    // create flutter engine & execute callback
    let flutterEngine = FlutterEngine(name: BG_ISOLATE_NAME, project: nil, allowHeadlessExecution: true)
    let isRunningEngine = flutterEngine.run(withEntrypoint: entrypoint, libraryURI: libraryURI)
    
    if isRunningEngine {
      // register plugins
      registerPlugins(flutterEngine)
      taskLifecycleListener.onEngineCreate(flutterEngine: flutterEngine)
      
      // create background channel
      let messenger = flutterEngine.binaryMessenger
      let backgroundChannel = FlutterMethodChannel(name: BG_CHANNEL_NAME, binaryMessenger: messenger)
      backgroundChannel.setMethodCallHandler(onMethodCall)
      
      self.flutterEngine = flutterEngine
      self.backgroundChannel = backgroundChannel
    }
  }
  
  func onMethodCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
      case "start":
        start()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
    }
  }
  
  private func start() {
    runIfNotDestroyed {
      runIfCallbackHandleExists {
        let serviceAction = serviceStatus.action
        let starter: FlutterForegroundTaskStarter
        if serviceAction == .API_START || serviceAction == .API_RESTART || serviceAction == .API_UPDATE {
          starter = .DEVELOPER
        } else {
          starter = .SYSTEM
        }
        
        backgroundChannel?.invokeMethod(ACTION_TASK_START, arguments: starter.rawValue) { _ in
          self.runIfNotDestroyed {
            self.isStarted = true
            let callbacks = self.startedCallbacks
            self.startedCallbacks = []
            callbacks.forEach { $0() }
            self.startRepeatTask()
          }
        }
        taskLifecycleListener.onTaskStart(starter: starter)
      }
    }
  }
  
  private func invokeTaskRepeatEvent() {
    backgroundChannel?.invokeMethod(ACTION_TASK_REPEAT_EVENT, arguments: nil)
    taskLifecycleListener.onTaskRepeatEvent()
  }
  
  private func startRepeatTask() {
    stopRepeatTask()
    
    let type = taskEventAction.type
    let interval = TimeInterval(Double(taskEventAction.interval) / 1000)
    
    if type == .NOTHING {
      return
    }
    
    if type == .ONCE {
      invokeTaskRepeatEvent()
      return
    }
    
    repeatTask = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
      self.invokeTaskRepeatEvent()
    }
  }
  
  private func stopRepeatTask() {
    repeatTask?.invalidate()
    repeatTask = nil
  }
  
  /// Calls [callback] once the task's onStart has finished.
  func whenStarted(_ callback: @escaping () -> Void) {
    if isDestroyed { return }
    if isStarted {
      callback()
    } else {
      startedCallbacks.append(callback)
    }
  }

  /// Runs onRepeatEvent once and calls [completion] when Dart has run it.
  func runRepeatEventOnce(completion: @escaping () -> Void) {
    guard !isDestroyed, let channel = backgroundChannel else {
      completion()
      return
    }
    channel.invokeMethod(ACTION_TASK_REPEAT_EVENT, arguments: nil) { _ in completion() }
    taskLifecycleListener.onTaskRepeatEvent()
  }

  func invokeMethod(_ method: String, arguments: Any?) {
    runIfNotDestroyed {
      backgroundChannel?.invokeMethod(method, arguments: arguments)
    }
  }
  
  func update(taskEventAction: ForegroundTaskEventAction) {
    runIfNotDestroyed {
      runIfCallbackHandleExists {
        self.taskEventAction = taskEventAction
        startRepeatTask()
      }
    }
  }
  
  /// Destroys the task. [completion] is called once Dart's onDestroy has
  /// finished and the engine is gone, or after 5 seconds at the latest: an
  /// onDestroy that never answers must not keep the engine alive.
  func destroy(reason: String = "stopped", completion: (() -> Void)? = nil) {
    if isDestroyed {
      completion?()
      return
    }
    stopRepeatTask()
    startedCallbacks = []

    // A Dart side that is still starting may call "start" now; answer it.
    backgroundChannel?.setMethodCallHandler { _, result in result(nil) }
    if taskData.callbackHandle == nil || backgroundChannel == nil {
      taskLifecycleListener.onEngineWillDestroy()
      destroyEngine()
      completion?()
    } else {
      var finished = false
      let finish: () -> Void = {
        if finished { return }
        finished = true
        self.destroyEngine()
        completion?()
      }
      let args: [String: Any] = ["isTimeout": false, "reason": reason]
      backgroundChannel?.invokeMethod(ACTION_TASK_DESTROY, arguments: args) { _ in finish() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish() }
      taskLifecycleListener.onTaskDestroy()
      taskLifecycleListener.onEngineWillDestroy()
    }

    isDestroyed = true
  }

  private func destroyEngine() {
    backgroundChannel?.setMethodCallHandler(nil)
    backgroundChannel = nil
    flutterEngine?.destroyContext()
    flutterEngine = nil
  }
  
  private func runIfCallbackHandleExists(call: () -> Void) {
    if taskData.callbackHandle == nil {
      return
    }
    call()
  }

  private func runIfNotDestroyed(call: () -> Void) {
    if isDestroyed {
      return
    }
    call()
  }
}
