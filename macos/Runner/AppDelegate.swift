import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var lifecycleChannel: FlutterMethodChannel?
  private weak var attachedWindow: NSWindow?
  private var fullScreenExitObserver: NSObjectProtocol?
  private var lifecycleReady = false
  private var allowMainWindowClose = false
  private var pendingHideToBackground = false

  func attachMainWindow(_ window: NSWindow, messenger: FlutterBinaryMessenger) {
    attachedWindow = window
    if let observer = fullScreenExitObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    fullScreenExitObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didExitFullScreenNotification,
      object: window,
      queue: .main
    ) { [weak self] _ in
      guard let self = self, self.pendingHideToBackground else { return }
      self.pendingHideToBackground = false
      self.performHideToBackground()
    }

    let channel = FlutterMethodChannel(
      name: "sm_remote/desktop_lifecycle",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "initialize":
        self.lifecycleReady = true
        result(nil)
      case "hideToBackground":
        self.hideMainWindowToBackground()
        result(nil)
      case "showFromBackground":
        self.showMainWindow()
        result(nil)
      case "allowExit":
        self.allowMainWindowClose = true
        self.pendingHideToBackground = false
        result(nil)
      case "terminate":
        self.allowMainWindowClose = true
        self.pendingHideToBackground = false
        result(nil)
        DispatchQueue.main.async {
          NSApp.terminate(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    lifecycleChannel = channel
  }

  func interceptMainWindowClose() -> Bool {
    guard lifecycleReady && !allowMainWindowClose else {
      return false
    }
    lifecycleChannel?.invokeMethod("closeRequested", arguments: nil)
    return true
  }

  private var targetWindow: NSWindow? {
    return attachedWindow ?? mainFlutterWindow
  }

  private func hideMainWindowToBackground() {
    guard let window = targetWindow else { return }
    if window.styleMask.contains(.fullScreen) {
      if !pendingHideToBackground {
        pendingHideToBackground = true
        window.toggleFullScreen(nil)
      }
      return
    }
    pendingHideToBackground = false
    performHideToBackground()
  }

  private func performHideToBackground() {
    guard let window = targetWindow else { return }
    window.orderOut(nil)
    if !NSApp.setActivationPolicy(.accessory) {
      NSApp.hide(nil)
    }
  }

  func showMainWindow() {
    pendingHideToBackground = false
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
    }
    NSApp.unhide(nil)
    if let window = targetWindow {
      if window.isMiniaturized {
        window.deminiaturize(nil)
      }
      window.makeKeyAndOrderFront(nil)
    }
    NSApp.activate(ignoringOtherApps: true)
    DispatchQueue.main.async { [weak self] in
      guard let self = self, !self.pendingHideToBackground else { return }
      if let window = self.targetWindow, window.isVisible {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
      }
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    let window = targetWindow
    if !flag || NSApp.isHidden || window == nil || window!.isMiniaturized || !window!.isVisible {
      showMainWindow()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
    return true
  }

  override func applicationWillTerminate(_ notification: Notification) {
    allowMainWindowClose = true
    pendingHideToBackground = false
    if let observer = fullScreenExitObserver {
      NotificationCenter.default.removeObserver(observer)
      fullScreenExitObserver = nil
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
