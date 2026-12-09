---
name: Menu Bar Popover
overview: Replace the status-item context menu with a compact native popover (connection/recording snapshot plus Scan/Stop/Split/Open Window), keep the Flutter RootShell as the full window that appears in the Dock, and add a split-recording API that rotates CSV/XDF without dropping BLE.
todos:
  - id: native-popover
    content: NSPopover + MenuBarPopoverView; Dock activation policy; drop LSUIElement and status NSMenu
    status: completed
  - id: dart-channel
    content: MacosMenuBarController setStatus + action dispatch; hide on launch; RootShell register session
    status: completed
  - id: split-recording
    content: AcquisitionSession.splitRecording + Split button on HomePage controls
    status: completed
  - id: verify-macos
    content: flutter build macos --debug; smoke popover vs Dock full window
    status: completed
isProject: false
---

# Menu-bar popover + Dock full window

## Behavior

```mermaid
flowchart LR
  StatusItem[Menu bar icon] -->|click| Popover[Native NSPopover]
  Popover -->|Open window| FullWin[Flutter RootShell]
  FullWin -->|appears in| Dock[Dock icon]
  FullWin -->|close| Hide[Hide window accessory policy]
  Hide --> StatusItem
  Popover -->|Scan Stop Split Reconnect Quit| Session[AcquisitionSession]
```

- **Startup:** accessory activation policy (no Dock), **main window hidden**. Only the menu-bar icon is visible.
- **Click the status item:** toggle a small **NSPopover** anchored to the item (not an NSMenu).
- **Open Window** in the popover: `NSApp.setActivationPolicy(.regular)`, show/focus the existing Flutter window, Dock icon appears like a normal app.
- **Close the full window:** hide (do not quit), switch back to `.accessory` so the Dock icon goes away; menu-bar item stays.
- **Quit** remains in the popover (and Cmd-Q).

Remove `LSUIElement` from [`macos/Runner/Info.plist`](macos/Runner/Info.plist) so Dock visibility can be toggled at runtime. Keep `applicationShouldTerminateAfterLastWindowClosed` = `false`.

## Native popover (not a second Flutter engine)

Acquisition lives in the **one** Dart isolate behind [`MainFlutterWindow`](macos/Runner/MainFlutterWindow.swift). A second Flutter engine in the popover could not share `AcquisitionSession`. Use AppKit:

- Rewrite [`macos/Runner/AppDelegate.swift`](macos/Runner/AppDelegate.swift): drop the context menu; status-item **button action** toggles `NSPopover` (`.transient`).
- New [`macos/Runner/MenuBarPopoverView.swift`](macos/Runner/MenuBarPopoverView.swift) (~320×240): state label + device name, battery, EEG Hz, packet count, short CSV path; buttons **Scan / Stop scan**, **Reconnect** (if preferred name), **Stop**, **Split**, **Open Window**, **Quit**.
- Extend channel `emotiv_logger/menubar`:
  - Dart → native: `setStatus` map (`label`, `deviceName`, `battery`, `eegHz`, `eegPackets`, `sessionFolder`, `canScan`, `scanning`, `streaming`, `canSplit`, `canReconnect`, `preferredName`).
  - Native → Dart: `scan`, `stopScan`, `reconnect`, `stop`, `split`, `showWindow`, `quit`.
- Channel methods `setActivationPolicy` / show/hide already needed for Dock: native `showMainWindow` / `hideMainWindow` set `.regular` vs `.accessory` and `window_manager.setSkipTaskbar`.

Add the Swift file to the Runner target (same group as AppDelegate; Xcode `pbxproj` Sources).

## Dart wiring

[`lib/app/macos_menu_bar.dart`](lib/app/macos_menu_bar.dart):

- Launch: `setPreventClose(true)`, **hide** the window (do not show on first frame).
- `syncFromAcquisitionState` pushes the full `setStatus` payload (not only tooltip).
- Handle native action calls by invoking `AcquisitionSession` (passed in via a setter from RootShell, or a static callback registered after providers exist).
- `showWindow` / `onWindowClose` call native policy + `windowManager.show/hide`.

[`lib/app/root_shell.dart`](lib/app/root_shell.dart): after providers are live, register the session on `MacosMenuBarController` and keep `ref.listen(acquisitionStateProvider)` for status push. Also push once with current state.

[`lib/app/home_page.dart`](lib/app/home_page.dart) `_Controls`: add a **Split** button next to Stop while streaming (same API as the popover).

## Split recording (new)

There is no split today — Stop is `disconnect()`. Add `AcquisitionSession.splitRecording()` in [`lib/acquisition/acquisition_session.dart`](lib/acquisition/acquisition_session.dart):

- Allowed only in `AcquisitionStreaming`.
- Keep BLE, decode, LSL, network; do **not** bump epoch / drop link listeners.
- Briefly `_acceptPackets = false`, `_csv.stop()` + `_xdf.stop()` (footers / `recordingStatus: complete`), `_liveSync.stop` for the old folder, then `_csv.startSession` + `_xdf.startSession` + `_liveSync.start` on the new `session_*` path, restore `_acceptPackets`.
- Emit `AcquisitionStreaming` with the new `sessionDir` and updated health.

Unit-test the split path with a fake/temp dir if an existing acquisition test harness is easy; otherwise a focused CSV/XDF rotate test around the sink start/stop sequence.

## Out of scope

- Second Flutter engine in the popover.
- Login-item auto-start.
- Restoring the Apple multicast entitlement.
