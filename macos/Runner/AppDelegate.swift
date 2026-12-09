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
  /// Control Center autosave slot; rotated only if a plain rebuild stays unhosted.
  private var statusAutosaveName: String = "EmotivAcqLoggerStatus"
  private var didRebuildForUnhosted = false
  private var didRotateAutosaveForUnhosted = false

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

    // LSUIElement=true → .accessory at process start. Show the main window
    // immediately (flips to .regular + Dock). Do NOT call
    // setActivationPolicy(.accessory) at launch: on macOS 26 that conflict can
    // get the status item permanently blocked by Control Center.
    rebuildStatusItem(reason: "didFinishLaunching")
    showMainWindow(notifyDart: false)

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      self?.recoverUnhostedStatusItemIfNeeded(reason: "t+1.5s")
    }
    // Hosting after an autosave rotate can take another beat.
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
      self?.recoverUnhostedStatusItemIfNeeded(reason: "t+3s")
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
      item.autosaveName = statusAutosaveName
    }

    guard let button = item.button else {
      NSLog("[MenuBar] status item button nil reason=%@", reason)
      item.isVisible = true
      statusItem = item
      return
    }

    // Always keep a readable title — this is the minimize-to-tray affordance.
    button.title = "EEG"
    button.imagePosition = .imageLeading
    applyStatusIcon(lastIconKey, to: button)

    button.toolTip = "Emotiv Acquisition — click for status / Open Window"
    button.setAccessibilityTitle("Emotiv Acquisition")
    button.setAccessibilityLabel("Emotiv Acquisition EEG")
    button.target = self
    button.action = #selector(togglePopover(_:))
    button.isEnabled = true
    button.appearsDisabled = false

    button.sizeToFit()
    // Keep enough room for the "EEG" title even if the glyph fails.
    item.length = max(button.fittingSize.width + 16, 52)
    item.isVisible = true
    statusItem = item

    logStatusItemHealth(reason: reason)
  }

  private func isStatusItemHealthy() -> Bool {
    guard let item = statusItem, item.isVisible else { return false }
    guard let window = item.button?.window else { return false }
    // Control Center can attach a window that never lands in the menu bar
    // (origin at 0,-N). Require a real on-screen menubar frame.
    let frame = window.frame
    guard frame.height >= 16, frame.width >= 8 else { return false }
    guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) })
            ?? NSScreen.main
    else { return false }
    let menuBarMinY = screen.frame.maxY - 40
    return frame.maxY >= menuBarMinY
  }

  private func recoverUnhostedStatusItemIfNeeded(reason: String) {
    logStatusItemHealth(reason: reason)
    guard !isStatusItemHealthy() else { return }
    // macOS 26 often leaves the first status item unhosted; a delayed rebuild
    // alone usually places it. Only rotate autosaveName if that still fails.
    if !didRebuildForUnhosted {
      didRebuildForUnhosted = true
      NSLog("[MenuBar] unhosted status item; rebuilding once (%@)", reason)
    } else if !didRotateAutosaveForUnhosted {
      didRotateAutosaveForUnhosted = true
      statusAutosaveName = "EmotivAcqLoggerStatusAlt"
      NSLog(
        "[MenuBar] still unhosted; rotating autosaveName to %@",
        statusAutosaveName
      )
    } else {
      NSLog("[MenuBar] unhosted status item; rebuilding (%@)", reason)
    }
    rebuildStatusItem(reason: "\(reason)-recover")
    // Log again after a short delay — CC often places the window after create.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
      self?.logStatusItemHealth(reason: "\(reason)-after-recover-settled")
    }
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
        // Never flip to .accessory — that drops the Dock and destroys status items.
        self?.hideMainWindow()
        result(nil)
      case "ensureStatusItem":
        // Always rebuild: a non-nil Swift ref can still be a zombie after
        // activation-policy churn or Control Center unhosting.
        // Do not recover/rotate here — Control Center hosting often lags ~1s;
        // applicationDidFinishLaunching's t+1.5s pass handles that.
        self?.rebuildStatusItem(reason: "dart-ensureStatusItem")
        result(nil)
      case "statusItemHealthy":
        result(self?.isStatusItemHealthy() ?? false)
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
    // Menu-bar icons must be templates (monochrome, alpha) or they vanish on
    // light/dark wallpapers. Keep the "EEG" title as the primary label.
    button.title = "EEG"

    let symbol: String = {
      switch key {
      case "recording", "recordingDim":
        return "circle.fill"
      case "connected":
        return "waveform.path.ecg"
      case "error":
        return "exclamationmark.triangle.fill"
      default:
        return "brain.head.profile"
      }
    }()
    if let image = NSImage(
      systemSymbolName: symbol,
      accessibilityDescription: "Emotiv Acquisition status"
    ) {
      let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
      let configured = image.withSymbolConfiguration(config) ?? image
      configured.isTemplate = true
      configured.size = NSSize(width: 18, height: 18)
      button.image = configured
      return
    }
    if let image = loadTrayStatusImageAsTemplate(key) {
      button.image = image
      return
    }
    button.image = nil
  }

  private func loadTrayStatusImageAsTemplate(_ key: String) -> NSImage? {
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
        image.isTemplate = true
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
      scheduleHostedStatusItemCheck(reason: "showMainWindow-settle")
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

  /// Hide the Flutter window without changing activation policy.
  /// Staying `.regular` keeps the Dock as a restore path and avoids AppKit
  /// destroying NSStatusItems on macOS 26.
  private func hideMainWindow() {
    popover?.performClose(nil)
    mainFlutterWindow?.orderOut(nil)
    rebuildStatusItem(reason: "hideMainWindow")
    scheduleHostedStatusItemCheck(reason: "hideMainWindow-settle")
  }

  private func scheduleHostedStatusItemCheck(reason: String) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
      self?.recoverUnhostedStatusItemIfNeeded(reason: reason)
    }
  }
}
