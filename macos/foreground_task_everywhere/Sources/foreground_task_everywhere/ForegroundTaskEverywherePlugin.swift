import Cocoa
import FlutterMacOS
import ServiceManagement

/// Native side of foreground_task_everywhere on macOS.
///
/// While the service runs it shows a menu bar (status) item whose tooltip is
/// the notification title and text and whose menu holds the notification
/// buttons plus "Open" and "Quit". Closing the main window hides it instead
/// of closing it (and, if asked, hides the Dock icon). An NSProcessInfo
/// activity keeps App Nap from throttling the app and, if asked, keeps the
/// Mac from idle sleep. Launch at login uses SMAppService (macOS 13+).
public class ForegroundTaskEverywherePlugin: NSObject, FlutterPlugin {
  private struct Button {
    let id: String
    let text: String
  }

  private let channel: FlutterMethodChannel
  private weak var registrar: FlutterPluginRegistrar?

  private var running = false
  private var allowClose = false
  private var statusItem: NSStatusItem?
  private var activity: NSObjectProtocol?
  private var closeInterceptor: WindowCloseInterceptor?

  private var title = ""
  private var text = ""
  private var buttons: [Button] = []
  private var keepAwake = false
  private var hideOnClose = true
  private var showOpenItem = true
  private var openLabel = "Open"
  private var showQuitItem = true
  private var quitLabel = "Quit"
  private var iconPath: String?
  private var hideDockIconWhenHidden = false

  private static let loginItemDefaultsKey = "foreground_task_everywhere.registeredLoginItem"

  init(channel: FlutterMethodChannel, registrar: FlutterPluginRegistrar) {
    self.channel = channel
    self.registrar = registrar
    super.init()
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "foreground_task_everywhere", binaryMessenger: registrar.messenger)
    let instance = ForegroundTaskEverywherePlugin(channel: channel, registrar: registrar)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  // MARK: - Method calls

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "startIndicator", "updateIndicator":
      if let args = args { apply(args) }
      if call.method == "startIndicator" {
        running = true
        allowClose = false
        installCloseInterceptor()
      }
      if running {
        showStatusItem()
        updateActivity()
        if let login = args?["launchAtLogin"] as? Bool { setLaunchAtLogin(login) }
      }
      result(nil)
    case "stopIndicator":
      stop()
      result(nil)
    case "showWindow":
      showMainWindow()
      result(nil)
    case "hideWindow":
      hideMainWindow()
      result(nil)
    case "isWindowVisible":
      result(isMainWindowVisible())
    case "quitApp":
      allowClose = true
      stop()
      NSApp.terminate(nil)
      result(nil)
    case "wasLaunchedAtLogin":
      // macOS gives an app no reliable signal for this.
      result(false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func apply(_ args: [String: Any]) {
    if let v = args["title"] as? String { title = v }
    if let v = args["text"] as? String { text = v }
    if let v = args["keepAwake"] as? Bool { keepAwake = v }
    if let list = args["buttons"] as? [[String: Any]] {
      buttons = list.compactMap { item in
        guard let id = item["id"] as? String, !id.isEmpty else { return nil }
        return Button(id: id, text: (item["text"] as? String) ?? id)
      }
    }
    if let d = args["desktop"] as? [String: Any] {
      if let v = d["hideWindowOnClose"] as? Bool { hideOnClose = v }
      if let v = d["showOpenMenuItem"] as? Bool { showOpenItem = v }
      if let v = d["openMenuLabel"] as? String { openLabel = v }
      if let v = d["showQuitMenuItem"] as? Bool { showQuitItem = v }
      if let v = d["quitMenuLabel"] as? String { quitLabel = v }
      if let v = d["macosHideDockIconWhenHidden"] as? Bool { hideDockIconWhenHidden = v }
      iconPath = d["macosStatusIconPath"] as? String
    }
  }

  // MARK: - Window

  private func mainWindow() -> NSWindow? {
    if let window = registrar?.view?.window { return window }
    return NSApp.mainWindow ?? NSApp.windows.first { $0.contentViewController is FlutterViewController }
  }

  private func installCloseInterceptor() {
    guard closeInterceptor == nil, let window = mainWindow() else { return }
    let interceptor = WindowCloseInterceptor(original: window.delegate) { [weak self] in
      guard let self = self, self.running, self.hideOnClose, !self.allowClose else {
        return false
      }
      self.hideMainWindow()
      return true
    }
    closeInterceptor = interceptor
    window.delegate = interceptor
  }

  private func showMainWindow() {
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
    }
    // unhide(_:) waits for the app to be activated, which can fail when
    // another app holds the focus; this one takes effect at once.
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    guard let window = mainWindow() else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  // Hides the whole app (like Cmd+H) rather than ordering the window out.
  // With the default Flutter template, which terminates after the last
  // window closes, ordering out the only window makes AppKit quit the app.
  private func hideMainWindow() {
    NSApp.hide(nil)
    if running && hideDockIconWhenHidden {
      NSApp.setActivationPolicy(.accessory)
    }
  }

  private func isMainWindowVisible() -> Bool {
    guard let window = mainWindow() else { return false }
    return window.isVisible && !window.isMiniaturized && !NSApp.isHidden
  }

  // MARK: - Status item

  private func showStatusItem() {
    let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    statusItem = item
    guard let button = item.button else { return }
    button.image = statusImage()
    button.toolTip = text.isEmpty ? title : "\(title)\n\(text)"
    button.target = self
    button.action = #selector(statusItemClicked(_:))
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
  }

  private func statusImage() -> NSImage? {
    if let path = iconPath, !path.isEmpty, let image = NSImage(contentsOfFile: path) {
      image.size = NSSize(width: 18, height: 18)
      image.isTemplate = true
      return image
    }
    guard let appIcon = NSApp.applicationIconImage?.copy() as? NSImage else { return nil }
    appIcon.size = NSSize(width: 18, height: 18)
    return appIcon
  }

  @objc private func statusItemClicked(_ sender: Any?) {
    let event = NSApp.currentEvent
    let isRightClick = event?.type == .rightMouseUp
      || (event?.modifierFlags.contains(.control) ?? false)
    if isRightClick {
      showMenu()
    } else {
      showMainWindow()
      channel.invokeMethod("onIndicatorPressed", arguments: nil)
    }
  }

  private func showMenu() {
    guard let item = statusItem else { return }
    let menu = NSMenu()
    let header = NSMenuItem(title: text.isEmpty ? title : "\(title) — \(text)", action: nil, keyEquivalent: "")
    header.isEnabled = false
    menu.addItem(header)
    if !buttons.isEmpty {
      menu.addItem(NSMenuItem.separator())
      for (index, b) in buttons.enumerated() {
        let entry = NSMenuItem(title: b.text, action: #selector(menuButton(_:)), keyEquivalent: "")
        entry.target = self
        entry.tag = index
        menu.addItem(entry)
      }
    }
    if showOpenItem || showQuitItem {
      menu.addItem(NSMenuItem.separator())
      if showOpenItem {
        let open = NSMenuItem(title: openLabel, action: #selector(menuOpen(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
      }
      if showQuitItem {
        let quit = NSMenuItem(title: quitLabel, action: #selector(menuQuit(_:)), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
      }
    }
    // Attach the menu only for this click, so a left click keeps opening the window.
    item.menu = menu
    item.button?.performClick(nil)
    item.menu = nil
  }

  @objc private func menuButton(_ sender: NSMenuItem) {
    guard sender.tag >= 0, sender.tag < buttons.count else { return }
    channel.invokeMethod("onButtonPressed", arguments: buttons[sender.tag].id)
  }

  @objc private func menuOpen(_ sender: NSMenuItem) {
    showMainWindow()
    channel.invokeMethod("onIndicatorPressed", arguments: nil)
  }

  @objc private func menuQuit(_ sender: NSMenuItem) {
    channel.invokeMethod("onQuitRequested", arguments: nil)
  }

  private func removeStatusItem() {
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
    }
    statusItem = nil
  }

  // MARK: - App Nap / sleep

  private func updateActivity() {
    if let current = activity {
      ProcessInfo.processInfo.endActivity(current)
      activity = nil
    }
    guard running else { return }
    // .userInitiated also prevents idle system sleep; the other option keeps
    // App Nap away but lets the Mac sleep.
    let options: ProcessInfo.ActivityOptions =
      keepAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep
    activity = ProcessInfo.processInfo.beginActivity(
      options: options, reason: "Foreground task is running")
  }

  // MARK: - Launch at login

  private func setLaunchAtLogin(_ on: Bool) {
    guard #available(macOS 13.0, *) else { return }
    let defaults = UserDefaults.standard
    do {
      if on {
        if SMAppService.mainApp.status != .enabled {
          try SMAppService.mainApp.register()
          defaults.set(true, forKey: Self.loginItemDefaultsKey)
        }
      } else if defaults.bool(forKey: Self.loginItemDefaultsKey) {
        // Remove only a login item this plugin added.
        try SMAppService.mainApp.unregister()
        defaults.removeObject(forKey: Self.loginItemDefaultsKey)
      }
    } catch {
      NSLog("foreground_task_everywhere: launch at login failed: \(error)")
    }
  }

  // MARK: - Stop

  private func stop() {
    let wasRunning = running
    running = false
    removeStatusItem()
    updateActivity()
    setLaunchAtLogin(false)
    // Without the status item a hidden window could not be reached any more.
    if wasRunning && !allowClose && !isMainWindowVisible() {
      showMainWindow()
    }
  }
}

/// Sits in front of the main window's delegate: asks the plugin whether a
/// close should become a hide, and forwards everything else to the original
/// delegate.
private class WindowCloseInterceptor: NSObject, NSWindowDelegate {
  weak var original: NSWindowDelegate?
  let hideInstead: () -> Bool

  init(original: NSWindowDelegate?, hideInstead: @escaping () -> Bool) {
    self.original = original
    self.hideInstead = hideInstead
    super.init()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if hideInstead() { return false }
    return original?.windowShouldClose?(sender) ?? true
  }

  override func responds(to aSelector: Selector!) -> Bool {
    if super.responds(to: aSelector) { return true }
    return original?.responds(to: aSelector) ?? false
  }

  override func forwardingTarget(for aSelector: Selector!) -> Any? {
    if let original = original, original.responds(to: aSelector) { return original }
    return super.forwardingTarget(for: aSelector)
  }
}
