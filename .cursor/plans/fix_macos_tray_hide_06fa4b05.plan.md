---
name: Fix macOS Tray Hide
overview: Minimize-to-tray did not crash the process; it flipped to `.accessory` (no Dock) while the EEG status item stayed hard to see, so the app looked dead. Stop the accessory policy flip on hide, keep `.regular` + Dock as a restore path, and force a visible status-item rebuild after hide.
todos:
  - id: native-no-accessory-hide
    content: "hideMainWindow: orderOut only; no setActivationPolicy(.accessory); rebuild status item"
    status: completed
  - id: dart-ensure-after-hide
    content: After macOS hideWindow, call ensureStatusItem
    status: completed
  - id: verify-minimize-restore
    content: "Release relaunch: minimize keeps Dock+EEG; restore via EEG/Dock"
    status: completed
isProject: false
---

# Fix macOS minimize-to-tray disappearing

## What the logs show

From your release run ([terminals/13.txt](/Users/pho/.cursor/projects/Users-pho-repo-EmotivEpocRepos2025-ACTIVE-DEV-flutter-application-final-emotiv-logger/terminals/13.txt)):

- Launch showed the window (`showMainWindow-policy`) — good.
- Status item eventually reported hosted at `frame={{1651, 1095}, …}` (right edge of the menu bar).
- After **Minimize to Tray**: `hideMainWindow-policy` then `hideMainWindow-settle` with a hosted frame — **no crash / quit** in the log. Flutter run stayed attached.

So the app almost certainly kept running as an accessory agent with the window ordered out and **no Dock**. If the “EEG” menu-bar item isn’t obvious (or sits under Control Center / the right-edge cluster), it feels like a crash.

```mermaid
sequenceDiagram
  participant User
  participant Dart as DesktopTray
  participant Native as AppDelegate
  User->>Dart: X then Minimize to Tray
  Dart->>Native: hideWindow
  Native->>Native: orderOut window
  Native->>Native: setActivationPolicy accessory
  Note over Native: Dock gone; status item destroyed then rebuilt
  Native->>Native: rebuildStatusItem
```

## Root cause

In [`macos/Runner/AppDelegate.swift`](macos/Runner/AppDelegate.swift), `hideMainWindow(changePolicy: true)` still does:

```swift
NSApp.setActivationPolicy(.accessory)
rebuildStatusItem(...)
```

On macOS 26, activation-policy changes destroy every `NSStatusItem`. Combined with `LSUIElement=true`, accessory mode removes the Dock escape hatch. That is exactly the “vanished” UX after minimize.

## Fix (concrete)

### 1. Never flip to accessory on hide — [`AppDelegate.swift`](macos/Runner/AppDelegate.swift)

- `hideMainWindow`: **only** `orderOut` the Flutter window (and close popover). Do **not** call `setActivationPolicy(.accessory)`.
- Keep activation policy `.regular` after launch so the Dock icon remains while minimized (click Dock / reopen already calls `showMainWindow`).
- After hide, still `rebuildStatusItem` / `scheduleHostedStatusItemCheck` so the EEG item is forced visible without a policy change.
- `showMainWindow`: unchanged (ensure `.regular`, order front, rebuild if needed).

### 2. Dart hide path — [`desktop_tray.dart`](lib/app/desktop_tray.dart)

- Keep `hideWindow()` as `windowManager.hide()` + native `hideWindow`.
- After native hide on macOS, call `ensureStatusItem` so Dart also requests a recreate once the window is gone.

### 3. Verify

- Restart `./scripts/run_release.sh` (native change).
- Launch: main window + Dock + **EEG** in menu bar.
- Close → Minimize to Tray: window hides; **Dock stays**; **EEG** stays; click EEG or Dock restores window.
- Quit from dialog still quits.

## Out of scope

- Removing `LSUIElement` (still needed for Control Center hosting on macOS 26).
- Windows/Linux tray behavior.
