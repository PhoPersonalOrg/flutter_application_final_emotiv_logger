import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var statusItem: NSStatusItem?
  private var menuBarChannel: FlutterMethodChannel?
  private var popover: NSPopover?
  private let popoverController = MenuBarPopoverViewController()

  override func applicationShouldTerminateAfterLastWindowClosed(
    _ sender: NSApplication
  ) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    showMainWindow(notifyDart: true)
    return false
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    hideMainWindow(changePolicy: false)
    setupPopover()
    setupMethodChannel()
    // Create the status item last. setActivationPolicy removes existing items.
    rebuildStatusItem()
    super.applicationDidFinishLaunching(notification)
  }

  /// AppKit drops NSStatusItems whenever the activation policy changes.
  private func rebuildStatusItem() {
    if let statusItem {
      NSStatusBar.system.removeStatusItem(statusItem)
      self.statusItem = nil
    }
    setupStatusItem()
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
      button.target = self
      button.action = #selector(togglePopover(_:))
    }
    statusItem = item
  }

  private func setupPopover() {
    let pop = NSPopover()
    pop.behavior = .transient
    pop.animates = true
    pop.contentSize = NSSize(width: 320, height: 248)
    pop.contentViewController = popoverController
    popoverController.onAction = { [weak self] action in
      self?.handlePopoverAction(action)
    }
    popover = pop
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
      case "setStatus":
        self?.applyStatus(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "showWindow":
        self?.showMainWindow(notifyDart: false)
        result(nil)
      case "hideWindow":
        self?.hideMainWindow(changePolicy: true)
        result(nil)
      case "ensureStatusItem":
        self?.rebuildStatusItem()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    menuBarChannel = channel
  }

  private func applyStatus(_ args: [String: Any]) {
    let label = args["label"] as? String ?? "Idle"
    statusItem?.button?.toolTip = "Emotiv Acquisition — \(label)"
    popoverController.apply(
      label: label,
      deviceName: args["deviceName"] as? String ?? "",
      battery: args["battery"] as? Int,
      eegHz: (args["eegHz"] as? NSNumber)?.doubleValue ?? 0,
      eegPackets: args["eegPackets"] as? Int ?? 0,
      sessionFolder: args["sessionFolder"] as? String ?? "",
      canScan: args["canScan"] as? Bool ?? false,
      scanning: args["scanning"] as? Bool ?? false,
      streaming: args["streaming"] as? Bool ?? false,
      canSplit: args["canSplit"] as? Bool ?? false,
      canReconnect: args["canReconnect"] as? Bool ?? false,
      preferredName: args["preferredName"] as? String ?? ""
    )
  }

  @objc private func togglePopover(_ sender: Any?) {
    guard let popover, let button = statusItem?.button else { return }
    if popover.isShown {
      popover.performClose(sender)
      return
    }
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    NSApp.activate(ignoringOtherApps: true)
  }

  private func handlePopoverAction(_ action: String) {
    switch action {
    case "showWindow":
      popover?.performClose(nil)
      showMainWindow(notifyDart: true)
    case "quit":
      NSApp.terminate(nil)
    default:
      menuBarChannel?.invokeMethod(action, arguments: nil)
    }
  }

  private func showMainWindow(notifyDart: Bool) {
    popover?.performClose(nil)
    // Policy change destroys the status item; recreate it immediately after.
    NSApp.setActivationPolicy(.regular)
    rebuildStatusItem()
    NSApp.activate(ignoringOtherApps: true)
    if let window = mainFlutterWindow {
      window.collectionBehavior.insert(.moveToActiveSpace)
      window.makeKeyAndOrderFront(nil)
      window.orderFrontRegardless()
    }
    if notifyDart {
      menuBarChannel?.invokeMethod("onShowWindow", arguments: nil)
    }
  }

  private func hideMainWindow(changePolicy: Bool) {
    popover?.performClose(nil)
    mainFlutterWindow?.orderOut(nil)
    if changePolicy {
      NSApp.setActivationPolicy(.accessory)
      rebuildStatusItem()
    }
  }
}
