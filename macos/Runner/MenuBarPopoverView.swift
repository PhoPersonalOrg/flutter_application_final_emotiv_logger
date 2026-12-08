import Cocoa

/// Compact status + quick actions shown from the menu-bar status item.
final class MenuBarPopoverViewController: NSViewController {
  var onAction: ((String) -> Void)?

  private let stateLabel = NSTextField(labelWithString: "Idle")
  private let deviceLabel = NSTextField(labelWithString: "No headset")
  private let metricsLabel = NSTextField(labelWithString: "—")
  private let sessionLabel = NSTextField(labelWithString: "")

  private let scanButton = NSButton(title: "Scan", target: nil, action: nil)
  private let reconnectButton = NSButton(title: "Reconnect", target: nil, action: nil)
  private let stopButton = NSButton(title: "Stop", target: nil, action: nil)
  private let splitButton = NSButton(title: "Split", target: nil, action: nil)
  private let openButton = NSButton(title: "Open Window", target: nil, action: nil)
  private let quitButton = NSButton(title: "Quit", target: nil, action: nil)

  private var scanning = false

  override func loadView() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 248))
    view = root

    stateLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    deviceLabel.font = .systemFont(ofSize: 12)
    deviceLabel.textColor = .secondaryLabelColor
    metricsLabel.font = .systemFont(ofSize: 12)
    metricsLabel.textColor = .secondaryLabelColor
    sessionLabel.font = .systemFont(ofSize: 11)
    sessionLabel.textColor = .tertiaryLabelColor
    sessionLabel.lineBreakMode = .byTruncatingMiddle
    sessionLabel.maximumNumberOfLines = 1

    for button in [scanButton, reconnectButton, stopButton, splitButton] {
      button.bezelStyle = .rounded
      button.setButtonType(.momentaryPushIn)
    }
    openButton.bezelStyle = .rounded
    openButton.setButtonType(.momentaryPushIn)
    quitButton.bezelStyle = .texturedRounded
    quitButton.setButtonType(.momentaryPushIn)

    scanButton.target = self
    scanButton.action = #selector(scanTapped)
    reconnectButton.target = self
    reconnectButton.action = #selector(reconnectTapped)
    stopButton.target = self
    stopButton.action = #selector(stopTapped)
    splitButton.target = self
    splitButton.action = #selector(splitTapped)
    openButton.target = self
    openButton.action = #selector(openTapped)
    quitButton.target = self
    quitButton.action = #selector(quitTapped)

    let info = NSStackView(views: [stateLabel, deviceLabel, metricsLabel, sessionLabel])
    info.orientation = .vertical
    info.alignment = .leading
    info.spacing = 4

    let row1 = NSStackView(views: [scanButton, reconnectButton])
    row1.orientation = .horizontal
    row1.spacing = 8
    row1.distribution = .fillEqually

    let row2 = NSStackView(views: [stopButton, splitButton])
    row2.orientation = .horizontal
    row2.spacing = 8
    row2.distribution = .fillEqually

    let stack = NSStackView(views: [info, row1, row2, openButton, quitButton])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -12),
      openButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
      quitButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
      row1.widthAnchor.constraint(equalTo: stack.widthAnchor),
      row2.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])

    apply(
      label: "Idle",
      deviceName: "",
      battery: nil,
      eegHz: 0,
      eegPackets: 0,
      sessionFolder: "",
      canScan: true,
      scanning: false,
      streaming: false,
      canSplit: false,
      canReconnect: false,
      preferredName: ""
    )
  }

  func apply(
    label: String,
    deviceName: String,
    battery: Int?,
    eegHz: Double,
    eegPackets: Int,
    sessionFolder: String,
    canScan: Bool,
    scanning: Bool,
    streaming: Bool,
    canSplit: Bool,
    canReconnect: Bool,
    preferredName: String
  ) {
    self.scanning = scanning
    stateLabel.stringValue = label
    let name = deviceName.isEmpty ? "No headset" : deviceName
    deviceLabel.stringValue = name

    var metrics: [String] = []
    if let battery {
      metrics.append("Battery \(battery)%")
    }
    if streaming || eegPackets > 0 {
      metrics.append(String(format: "EEG %.0f Hz", eegHz))
      metrics.append("\(eegPackets) pkts")
    }
    metricsLabel.stringValue = metrics.isEmpty ? "Not recording" : metrics.joined(separator: "  ·  ")
    sessionLabel.stringValue = sessionFolder
    sessionLabel.isHidden = sessionFolder.isEmpty

    scanButton.title = scanning ? "Stop scan" : "Scan"
    scanButton.isEnabled = canScan
    scanButton.isHidden = streaming

    reconnectButton.title = preferredName.isEmpty ? "Reconnect" : "Reconnect \(preferredName)"
    reconnectButton.isEnabled = canReconnect
    reconnectButton.isHidden = streaming || !canReconnect

    stopButton.isEnabled = streaming
    splitButton.isEnabled = canSplit
  }

  @objc private func scanTapped() {
    onAction?(scanning ? "stopScan" : "scan")
  }

  @objc private func reconnectTapped() {
    onAction?("reconnect")
  }

  @objc private func stopTapped() {
    onAction?("stop")
  }

  @objc private func splitTapped() {
    onAction?("split")
  }

  @objc private func openTapped() {
    onAction?("showWindow")
  }

  @objc private func quitTapped() {
    onAction?("quit")
  }
}
