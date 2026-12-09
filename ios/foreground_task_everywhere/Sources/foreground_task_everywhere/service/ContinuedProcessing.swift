import BackgroundTasks
import Foundation

/// iOS 26+: BGContinuedProcessingTask, the closest iOS has to an Android
/// foreground service (upstream issue #381). The user starts some work in the
/// app, the app asks for continued processing, and iOS keeps the app running
/// in the background while the work reports progress, showing that progress
/// in a system banner. iOS may end it at any time; the task's
/// onIOSContinuedProcessingExpired then runs.
///
/// The app's Info.plist must list "<bundle id>.foreground_task_everywhere.continued.*"
/// under BGTaskSchedulerPermittedIdentifiers.
final class ContinuedProcessing {
  static let shared = ContinuedProcessing()

  /// The status of the last request: "idle", "pending", "running",
  /// "expired" or "finished".
  private(set) var state: String = "idle"
  private var pendingProgress: (Double?, String?, String?)? = nil
  private var current: AnyObject? = nil
  private var onExpired: (() -> Void)? = nil

  static var identifierPrefix: String {
    return (Bundle.main.bundleIdentifier ?? "app") + ".foreground_task_everywhere.continued"
  }

  static var isSupported: Bool {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
      return permitted.contains(identifierPrefix + ".*")
    }
    #endif
    return false
  }

  /// Asks iOS to keep running. Returns an error message, or nil on success.
  func start(title: String, subtitle: String, onExpired: @escaping () -> Void) -> String? {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      guard ContinuedProcessing.isSupported else {
        return "Add \(ContinuedProcessing.identifierPrefix).* to BGTaskSchedulerPermittedIdentifiers in Info.plist."
      }
      finish(success: true)
      self.onExpired = onExpired
      // A unique identifier per request, registered right before submitting:
      // one handler for the wildcard does not receive them on iOS 26.0.
      let identifier = ContinuedProcessing.identifierPrefix + "." + UUID().uuidString
      let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: DispatchQueue.main) { task in
        guard let task = task as? BGContinuedProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self.run(task)
      }
      guard registered else { return "Could not register \(identifier)." }
      let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
      request.strategy = .fail
      do {
        try BGTaskScheduler.shared.submit(request)
      } catch {
        return "\(error)"
      }
      state = "pending"
      return nil
    }
    #endif
    return "BGContinuedProcessingTask needs iOS 26."
  }

  /// [fraction] is 0...1. Title and subtitle change the system banner.
  func update(fraction: Double?, title: String?, subtitle: String?) {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *), let task = current as? BGContinuedProcessingTask {
      apply(task, fraction, title, subtitle)
      return
    }
    #endif
    if state == "pending" {
      pendingProgress = (fraction, title, subtitle)
    }
  }

  func finish(success: Bool) {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *), let task = current as? BGContinuedProcessingTask {
      task.progress.completedUnitCount = task.progress.totalUnitCount
      task.setTaskCompleted(success: success)
    }
    #endif
    if current != nil || state == "pending" {
      state = "finished"
    }
    current = nil
    pendingProgress = nil
    onExpired = nil
  }

  #if compiler(>=6.2)
  @available(iOS 26.0, *)
  private func run(_ task: BGContinuedProcessingTask) {
    current = task
    state = "running"
    task.progress.totalUnitCount = 1000
    if let p = pendingProgress {
      apply(task, p.0, p.1, p.2)
      pendingProgress = nil
    }
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async {
        guard let self = self, self.current === task else { return }
        let expired = self.onExpired
        self.current = nil
        self.onExpired = nil
        self.state = "expired"
        expired?()
        task.setTaskCompleted(success: false)
      }
    }
  }

  @available(iOS 26.0, *)
  private func apply(_ task: BGContinuedProcessingTask, _ fraction: Double?, _ title: String?, _ subtitle: String?) {
    if let f = fraction {
      task.progress.completedUnitCount = Int64(max(0, min(1, f)) * 1000)
    }
    if title != nil || subtitle != nil {
      task.updateTitle(title ?? task.title, subtitle: subtitle ?? task.subtitle)
    }
  }
  #endif
}
