---
name: Restore macOS MenuBar
overview: The missing Dock/window is expected for this LSUIElement agent; the real break is the menu-bar status item failing to host (likely macOS 26 Control Center again), which leaves a running Flutter process with no UI. Diagnose via [MenuBar] health logs, harden status-item recreate, escape Control Center blocks, and add a debug recovery path so the window can appear when the tray is dead.
todos:
  - id: diagnose-health
    content: Kill zombies; launch macOS debug; read [MenuBar] health for buttonWindow nil vs ok
    status: completed
  - id: harden-ensure
    content: Rebuild status item when unhealthy/zombie; rotate autosaveName if unhosted
    status: completed
  - id: cc-escape
    content: "If still blocked: clear CC prefs and/or rotate bundle ID like d068d2c"
    status: completed
  - id: debug-fallback
    content: Debug-only auto showWindow when status item fails to host
    status: completed
  - id: verify-lifecycle
    content: Confirm EEG tray → popover → Open Window Dock → close keeps tray
    status: completed
isProject: false
---

# Restore macOS menu-bar UI

## What you are seeing

This app is a **menu-bar agent**, not a normal Dock app:

- [`macos/Runner/Info.plist`](macos/Runner/Info.plist) sets `LSUIElement=true` → **no Dock icon at launch is intentional**
- [`MainFlutterWindow.swift`](macos/Runner/MainFlutterWindow.swift) and [`AppDelegate.swift`](macos/Runner/AppDelegate.swift) `orderOut` the Flutter window at startup
- The only entry point is the **NSStatusItem** (“EEG”); Open Window then flips to `.regular` and shows Dock + window

So “Flutter stop button lit, no Dock, no window” is consistent with a live engine. The break is: **status item not visible / not hosted**, so there is no way to open the window.

```mermaid
flowchart TD
  launch[Launch LSUIElement agent]
  status[NSStatusItem EEG]
  popover[Native popover]
  window[Flutter window + Dock]
  launch --> status
  status -->|click| popover
  popover -->|Open Window| window
  window -->|close| status
```

## Most likely root cause

Same class of failure already fixed earlier today in [Fix Missing MenuBar Icon](fix_missing_menubar_icon_ae3cd86d.plan.md) / commit `d068d2c`:

- On **macOS 26**, Control Center can create the in-process `NSStatusItem` but **refuse to host** it (`button.window == nil` in `[MenuBar] health` logs)
- Previously `com.PhoHale.flutterApplicationFinalEmotivLogger` was blocked; ID was rotated to `com.PhoHale.emotivAcquisitionLogger`
- Current prefs still show `NSStatusItem Visible EmotivAcquisition = 1`, but `BentoBoxCustomizationState` has `"RemovedControl": true` — CC customization state may again be suppressing hosting
- Secondary code bug: native `ensureStatusItem` only rebuilds when `statusItem == nil`. A zombie item (non-nil Swift ref, no hosted window) is left as-is:

```163:169:macos/Runner/AppDelegate.swift
      case "ensureStatusItem":
        if self?.statusItem == nil {
          self?.rebuildStatusItem(reason: "dart-ensureStatusItem")
        } else {
          self?.statusItem?.isVisible = true
          self?.logStatusItemHealth(reason: "dart-ensureStatusItem-existing")
        }
```

Uncommitted AppIcon PNG / entitlements-key-order changes are **not** a plausible cause (icons are Dock/AppIcon catalog only; tray glyphs already exist under `assets/tray_status_*`).

## Fix plan

### 1. Diagnose the live process (confirm host vs zombie)

- Kill stale `flutter_application_final_emotiv_logger` / orphan `flutter_tools` daemons so only one run exists
- Launch Debug `.app` (or `flutter run -d macos`) and capture Console / stderr for `[MenuBar] health …`
- Interpret:
  - **no `[MenuBar]` lines** → `applicationDidFinishLaunching` never completed
  - **`buttonWindow=nil`** → Control Center not hosting (prior failure mode)
  - **`buttonWindow=ok` + frame on menubar** → item exists but may be overflowed / zero-size / wrong display; inspect visually and AX

### 2. Harden status-item lifecycle — [`AppDelegate.swift`](macos/Runner/AppDelegate.swift)

- Change `ensureStatusItem` to **always** `rebuildStatusItem` (or rebuild whenever `button?.window == nil` / `!isVisible`)
- After launch (+ Dart `ensureStatusItem`), if health still reports `buttonWindow=nil`, rotate `autosaveName` once and rebuild (escape stale CC slot `EmotivAcquisition`)
- Keep existing rules: do **not** call `setActivationPolicy(.accessory)` at launch; only flip `.regular` ↔ `.accessory` on Open Window / hide-from-regular, and rebuild after every policy change
- Keep strong `statusItem` + visible `EEG` title fallback

### 3. Escape Control Center block if health stays `buttonWindow=nil`

- Clear CC status-item keys for this app’s autosave names (`EmotivAcquisition`, `EmotivEEGStatusZ9`) from `com.apple.controlcenter` prefs and reset `BentoBoxCustomizationState` RemovedControl if still stuck
- If still blocked for bundle `com.PhoHale.emotivAcquisitionLogger`, rotate macOS bundle ID again in [`macos/Runner/Configs/AppInfo.xcconfig`](macos/Runner/Configs/AppInfo.xcconfig) + matching `project.pbxproj` entries (same approach as `d068d2c`), then clean rebuild

### 4. Debug recovery so a dead tray cannot lock you out — [`desktop_tray.dart`](lib/app/desktop_tray.dart)

- After macOS `ensureStatusItem`, add a short delayed native health probe (new channel method e.g. `statusItemHealthy` returning whether `button?.window != nil`)
- In **debug** profile only: if unhealthy, call `showWindow()` once so Dock + main window appear and development can continue
- Do not change release agent behavior beyond the hardened rebuild

### 5. Verify

- Clean relaunch: menu bar shows **EEG** (or tray glyph); click opens popover; Open Window → Dock + Flutter UI; close → menu-bar-only with icon still present
- Confirm `[MenuBar] health` reports `buttonWindow=ok` at launch and at t+1.5s
- Confirm no Dock until Open Window (expected agent behavior)

## Out of scope

- Reverting Apple AppIcon generator work (unrelated)
- Changing Windows/Linux tray paths
