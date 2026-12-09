import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var statusItem: NSStatusItem?
  private var menuBarChannel: FlutterMethodChannel?
  private var popover: NSPopover?
  private let popoverController = MenuBarPopoverViewController()
  /// Last tray overlay key from Dart (`recording`, `recordingDim`, …).
  private var lastIconKey: String = "noHeadset"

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
    // Do NOT call super.applicationDidFinishLaunching — FlutterAppDelegate does
    // not implement that ObjC selector, and the call crashes before our setup.
    NSLog("[MenuBar] didFinishLaunching policy=%d", NSApp.activationPolicy().rawValue)

    // Menu-bar agents have no visible windows; without this, macOS TAL kills the
    // process shortly after launch and the status item disappears with it.
    ProcessInfo.processInfo.disableAutomaticTermination("Emotiv menu-bar agent")
    ProcessInfo.processInfo.disableSuddenTermination()

    setupPopover()
    setupMethodChannel()

    // LSUIElement=true → already .accessory at launch. Do NOT call
    // setActivationPolicy(.accessory) here: on macOS 26 that conflict can get the
    // status item permanently blocked by Control Center.
    mainFlutterWindow?.orderOut(nil)
    rebuildStatusItem(reason: "didFinishLaunching")

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      self?.logStatusItemHealth(reason: "t+1.5s")
    }
  }

  /// AppKit drops NSStatusItems whenever the activation policy changes.
  private func rebuildStatusItem(reason: String) {
    if let statusItem {
      NSStatusBar.system.removeStatusItem(statusItem)
      self.statusItem = nil
    }
    setupStatusItem(reason: reason)
  }

  private func setupStatusItem(reason: String) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    // Set autosaveName before isVisible so Control Center restores the right slot.
    if #available(macOS 10.12, *) {
      item.autosaveName = "EmotivAcquisition"
    }

    guard let button = item.button else {
      NSLog("[MenuBar] status item button nil reason=%@", reason)
      item.isVisible = true
      statusItem = item
      return
    }

    button.title = "EEG"
    button.imagePosition = .imageLeading
    applyStatusIcon(lastIconKey, to: button)

    button.toolTip = "Emotiv Acquisition"
    button.setAccessibilityTitle("Emotiv Acquisition")
    button.setAccessibilityLabel("Emotiv Acquisition EEG")
    button.target = self
    button.action = #selector(togglePopover(_:))
    button.isEnabled = true
    button.appearsDisabled = false

    button.sizeToFit()
    item.length = max(button.fittingSize.width + 12, 44)
    item.isVisible = true
    statusItem = item

    logStatusItemHealth(reason: reason)
  }

  private func logStatusItemHealth(reason: String) {
    guard let item = statusItem else {
      NSLog("[MenuBar] health reason=%@ statusItem=nil", reason)
      return
    }
    let button = item.button
    let window = button?.window
    NSLog(
      "[MenuBar] health reason=%@ visible=%d title=%@ length=%.1f buttonWindow=%@ frame=%@",
      reason,
      item.isVisible,
      button?.title ?? "",
      item.length,
      window == nil ? "nil" : "ok",
      window.map { NSStringFromRect($0.frame) } ?? "nil"
    )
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
      NSLog("[MenuBar] setupMethodChannel skipped: no FlutterViewController")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        self?.setupMethodChannel()
      }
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
      case "setStatusIcon":
        let key = (call.arguments as? [String: Any])?["iconKey"] as? String
        self?.applyStatusIconKey(key)
        result(nil)
      case "showWindow":
        self?.showMainWindow(notifyDart: false)
        result(nil)
      case "hideWindow":
        // Policy flip only when leaving .regular (after Open Window). Hide while
        // already accessory must not call setActivationPolicy — that drops items.
        self?.hideMainWindow(changePolicy: true)
        result(nil)
      case "ensureStatusItem":
        if self?.statusItem == nil {
          self?.rebuildStatusItem(reason: "dart-ensureStatusItem")
        } else {
          self?.statusItem?.isVisible = true
          self?.logStatusItemHealth(reason: "dart-ensureStatusItem-existing")
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    menuBarChannel = channel
    NSLog("[MenuBar] method channel registered")
  }

  private func applyStatus(_ args: [String: Any]) {
    let label = args["label"] as? String ?? "Idle"
    statusItem?.button?.toolTip = "Emotiv Acquisition — \(label)"
    if let iconKey = args["iconKey"] as? String {
      applyStatusIconKey(iconKey)
    }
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

  private func applyStatusIconKey(_ key: String?) {
    let resolved = key?.isEmpty == false ? key! : lastIconKey
    lastIconKey = resolved
    guard let button = statusItem?.button else { return }
    applyStatusIcon(resolved, to: button)
    button.sizeToFit()
    statusItem?.length = max(button.fittingSize.width + 12, 44)
  }

  private func applyStatusIcon(_ key: String, to button: NSStatusBarButton) {
    if let image = loadTrayStatusImage(key) {
      image.isTemplate = false
      button.image = image
      return
    }
    // SF Symbol fallback when Flutter assets are not yet on disk.
    let (symbol, color): (String, NSColor) = {
      switch key {
      case "recording":
        return ("circle.fill", NSColor.systemRed)
      case "recordingDim":
        return ("circle", NSColor.systemRed.withAlphaComponent(0.45))
      case "connected":
        return ("triangle.fill", NSColor.systemGreen)
      case "error":
        return ("xmark", NSColor.systemRed)
      default:
        return ("triangle.fill", NSColor.systemYellow)
      }
    }()
    if let image = NSImage(
      systemSymbolName: symbol,
      accessibilityDescription: "Emotiv Acquisition status"
    ) {
      let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
      let configured = image.withSymbolConfiguration(config) ?? image
      configured.isTemplate = false
      button.image = configured
      return
    }
    button.image = nil
  }

  private func loadTrayStatusImage(_ key: String) -> NSImage? {
    let fileName: String
    switch key {
    case "recording":
      fileName = "tray_status_recording.png"
    case "recordingDim":
      fileName = "tray_status_recording_dim.png"
    case "connected":
      fileName = "tray_status_connected.png"
    case "error":
      fileName = "tray_status_error.png"
    default:
      fileName = "tray_status_no_headset.png"
    }
    let relative = "assets/\(fileName)"
    for base in flutterAssetsBaseURLs() {
      let url = base.appendingPathComponent(relative)
      if let image = NSImage(contentsOf: url) {
        image.size = NSSize(width: 18, height: 18)
        return image
      }
    }
    return nil
  }

  private func flutterAssetsBaseURLs() -> [URL] {
    var urls: [URL] = []
    let main = Bundle.main.bundleURL
    urls.append(
      main
        .appendingPathComponent("Contents/Frameworks/App.framework/Resources/flutter_assets")
    )
    if let resourceURL = Bundle.main.resourceURL {
      urls.append(resourceURL.appendingPathComponent("flutter_assets"))
    }
    return urls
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
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
      rebuildStatusItem(reason: "showMainWindow-policy")
    }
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
    // Only flip policy when leaving .regular. Accessory→accessory is a no-op
    // that still destroys every NSStatusItem if we call setActivationPolicy.
    if changePolicy, NSApp.activationPolicy() == .regular {
      NSApp.setActivationPolicy(.accessory)
      rebuildStatusItem(reason: "hideMainWindow-policy")
    }
  }
}
