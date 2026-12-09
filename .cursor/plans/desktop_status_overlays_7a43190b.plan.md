---
name: Desktop status overlays
overview: Drive tray (and Windows taskbar) icons from acquisition state with four pre-baked overlay variants—recording flash, connected, no headset, error—reusing the existing `syncFromAcquisitionState` path on macOS, Windows, and Linux.
todos:
  - id: assets-status
    content: Create 5 composited tray_status_*.png assets + register in pubspec (and macOS asset catalog if needed)
    status: completed
  - id: dart-visual
    content: Add TrayIconVisual mapping, flash timer, setIcon + Windows windowManager.setIcon in desktop_tray.dart
    status: completed
  - id: macos-icon
    content: Handle iconKey in AppDelegate setStatus to update NSStatusItem image
    status: completed
  - id: verify-desktop
    content: Smoke-test Windows (and macOS if available) state transitions without icon thrash
    status: completed
isProject: false
---

# Desktop tray/window status overlays

## Baseline

[`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart) already rebuilds tooltip/menu from `AcquisitionState` via `syncFromAcquisitionState`, but the tray glyph is set **once** at init (`assets/tray_icon.png` / `.ico`). macOS [`AppDelegate.swift`](macos/Runner/AppDelegate.swift) likewise freezes the `NSStatusItem` SF Symbol at creation and only refreshes popover text.

`tray_manager` / native status item have **no badge API** — status means swapping the icon image. Window/taskbar: use `window_manager.setIcon` on **Windows only** (documented platform); macOS Dock text badges are a poor fit for shapes, so menu-bar is the macOS surface.

## Visual model

Keep the existing tray base icon and **corner-overlay** badges (pre-composited assets, not runtime drawing):

| Visual | Meaning | Acquisition mapping |
|--------|---------|---------------------|
| Red circle (flashing) | Active recording | `AcquisitionStreaming` (CSV session live) |
| Green triangle | Headset connected | `AcquisitionConnecting`, `AcquisitionPreparing` |
| Yellow triangle | No headset | `AcquisitionIdle`, `AcquisitionScanning`, `AcquisitionStopping` |
| Red X | Disconnected / error | `AcquisitionFailed`, `AcquisitionReconnecting` |

**Priority** (first match wins): recording → error/disconnect → connected → no headset.

**Flashing**: `Timer.periodic` (~500 ms) toggles between `…_recording.png` and `…_recording_dim.png` (same badge, lower opacity / hollow) only while the resolved visual is recording. Cancel the timer on any other visual or `dispose`.

```mermaid
flowchart TD
  sync[syncFromAcquisitionState]
  map[TrayIconVisual.fromAcquisition]
  sync --> map
  map -->|Streaming| rec[recording + flash timer]
  map -->|Failed or Reconnecting| err[error X]
  map -->|Connecting or Preparing| ok[connected triangle]
  map -->|Idle Scanning Stopping| none[no headset triangle]
  rec --> apply[applyIconIfChanged]
  err --> apply
  ok --> apply
  none --> apply
  apply --> winLin[tray_manager.setIcon]
  apply --> mac[MethodChannel setStatus iconKey]
  apply --> winTask[window_manager.setIcon on Windows]
```

## Assets

Add composited tray glyphs under `assets/` (and register in [`pubspec.yaml`](pubspec.yaml)):

- `tray_icon.png` (existing base) + overlays baked into:
  - `tray_status_recording.png` / `tray_status_recording_dim.png`
  - `tray_status_connected.png`
  - `tray_status_no_headset.png`
  - `tray_status_error.png`
- Windows: prefer the same **PNG** paths for status swaps (existing ICO fallback only for the initial base if needed). Avoid maintaining a parallel `.ico` set unless `setIcon(png)` fails in smoke test.

Generate the five status PNGs during implementation (small script or editor export): 32×32 (and 16×16 if needed), base icon with a clear corner badge (circle / triangle / X) in the colors above. Keep shapes simple and high-contrast for tray size.

## Code changes

### 1. Shared visual enum + apply path — [`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart)

- Add `enum TrayIconVisual { recording, connected, noHeadset, error }` with `fromAcquisition(AcquisitionState)`.
- Track `_currentVisual` / `_flashOn`; only call `setIcon` when the resolved asset path changes (same fingerprint idea as `menuFingerprint` so EEG Hz ticks do not thrash the icon).
- In `syncFromAcquisitionState`, after building `_TrayStatus`, resolve visual → start/stop flash timer → `_applyTrayIcon(visual, flashOn)`.
- `_applyTrayIcon`:
  - **Windows/Linux**: `trayManager.setIcon(assetPath)`; on Windows also `windowManager.setIcon(assetPath)` so the taskbar matches while the window is visible.
  - **macOS**: pass `iconKey` (string matching the enum name) in existing `setStatus` args (extend `toMacArgs()`).

### 2. macOS native — [`macos/Runner/AppDelegate.swift`](macos/Runner/AppDelegate.swift) (+ popover if needed)

- In `setStatus`, read `iconKey` and update `NSStatusItem.button.image` (and keep `isTemplate = false` for colored badges, or use colored SF Symbols: `circle.fill`, `triangle.fill`, `xmark` with `NSImage` tint).
- Prefer **bundled PNG assets** in the macOS runner (same five images copied into `macos/Runner/Assets.xcassets` or referenced from Flutter assets via path) so Win/Linux/mac look identical; SF Symbol fallback only if asset missing.
- Flashing: driven from Dart (alternating `iconKey` `recording` / `recordingDim`) so Swift stays a dumb setter — no native timer.

### 3. Wiring

No new call sites: [`lib/app/root_shell.dart`](lib/app/root_shell.dart) already listens to `acquisitionStateProvider` → `syncFromAcquisitionState`. Ensure `dispose()` cancels the flash timer and removes listeners as today.

### 4. Verify

- `fvm flutter pub get`
- Windows smoke: idle → yellow; connect → green; stream → red flash; disconnect/fail → red X; taskbar icon tracks while window open; tray icon tracks while hidden.
- macOS: menu-bar image follows the same keys via `setStatus`.
- Confirm high-frequency health updates do not spam `setIcon` (only visual/flash edge).

## Out of scope

- Linux/macOS **window** icon mutation (no reliable `window_manager` API for colored overlays).
- Mobile notification badges.
- Redesigning the macOS popover UI beyond feeding `iconKey`.
