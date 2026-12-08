import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var statusItem: NSStatusItem?
  private var menuBarChannel: FlutterMethodChannel?

  override func applicationShouldTerminateAfterLastWindowClosed(
    _ sender: NSApplication
  ) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    setupStatusItem()
    setupMethodChannel()
    super.applicationDidFinishLaunching(notification)
  }

  private func setupStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    if let button = item.button {
      if let image = NSImage(
        systemSymbolName: "brain.head.profile",
        accessibilityDescription: "Emotiv Acquisition"
      ) {
        image.isTemplate = true
        button.image = image
      } else {
        button.title = "EEG"
      }
      button.toolTip = "Emotiv Acquisition"
    }

    let menu = NSMenu()
    let showItem = NSMenuItem(
      title: "Show Window",
      action: #selector(showMainWindow),
      keyEquivalent: ""
    )
    showItem.target = self
    menu.addItem(showItem)
    menu.addItem(NSMenuItem.separator())
    let quitItem = NSMenuItem(
      title: "Quit Emotiv Acquisition",
      action: #selector(quitApp),
      keyEquivalent: "q"
    )
    quitItem.target = self
    menu.addItem(quitItem)
    item.menu = menu
    statusItem = item
  }

  private func setupMethodChannel() {
    guard
      let controller = mainFlutterWindow?.contentViewController as? FlutterViewController
    else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "emotiv_logger/menubar",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setTooltip":
        let tooltip = (call.arguments as? [String: Any])?["tooltip"] as? String
        self?.statusItem?.button?.toolTip = tooltip ?? "Emotiv Acquisition"
        result(nil)
      case "showWindow":
        self?.showMainWindow()
        result(nil)
      case "hideWindow":
        self?.hideMainWindow()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    menuBarChannel = channel
  }

  @objc private func showMainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    if let window = mainFlutterWindow {
      window.makeKeyAndOrderFront(nil)
    } else {
      for window in NSApp.windows where window.isVisible == false || window.canBecomeKey {
        window.makeKeyAndOrderFront(nil)
      }
    }
    menuBarChannel?.invokeMethod("onShowWindow", arguments: nil)
  }

  @objc private func hideMainWindow() {
    mainFlutterWindow?.orderOut(nil)
  }

  @objc private func quitApp() {
    NSApp.terminate(nil)
  }
}
