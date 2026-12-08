---
name: Fix Missing MenuBar Icon
overview: The status item is being destroyed after creation (activation-policy churn from Dart hideWindow, and/or creation before FlutterAppDelegate finishes launching) and may also render blank when the SF Symbol has no configured size/title. Fix launch order, stop policy flips on hide-while-accessory, and make the status button always visibly titled.
todos:
  - id: native-status-lifecycle
    content: Fix AppDelegate launch order, policy-safe hide/show, always-visible status button
    status: completed
  - id: dart-no-policy-churn
    content: Stop Dart hide/startup from forcing setActivationPolicy; only ensureStatusItem
    status: completed
  - id: rebuild-verify
    content: Kill old process, rebuild, confirm menu-bar icon + popover + Dock toggle
    status: in_progress
isProject: false
---

# Fix missing macOS menu-bar icon

## Root cause

The app is correctly an agent (`LSUIElement=true`, process `background only`). The status item is still missing because of two bugs in the current wire-up:

1. **Creation order** in [`macos/Runner/AppDelegate.swift`](macos/Runner/AppDelegate.swift): `rebuildStatusItem()` runs **before** `super.applicationDidFinishLaunching`. Flutter’s AppDelegate finish path can wipe early AppKit UI setup. Status item must be created **after** `super`.

2. **Policy churn on every Dart hide**: [`lib/app/macos_menu_bar.dart`](lib/app/macos_menu_bar.dart) `ensureInitialized` / `hideWindow` call native `hideWindow`, which currently does `setActivationPolicy(.accessory)`. AppKit **removes all status items** on activation-policy changes. Even with an immediate `rebuildStatusItem()`, racing Dart `window_manager.hide()` + channel calls can leave no item. With `LSUIElement` already set, switching to `.accessory` on hide is unnecessary.

Secondary UX risk: SF Symbol `brain.head.profile` may attach an image with no usable size and **no title**, producing a zero-width / blank status button.

```mermaid
sequenceDiagram
  participant Native as AppDelegate
  participant Super as FlutterAppDelegate
  participant Dart as MacosMenuBarController
  Native->>Native: rebuildStatusItem
  Native->>Super: applicationDidFinishLaunching
  Note over Super: can disturb early status item
  Dart->>Native: hideWindow changePolicy true
  Native->>Native: setActivationPolicy accessory
  Note over Native: AppKit drops status item
```

## Fix (concrete)

### 1. Native status item lifecycle — [`AppDelegate.swift`](macos/Runner/AppDelegate.swift)

- Call `super.applicationDidFinishLaunching` **first**, then `setupPopover`, `setupMethodChannel`, `rebuildStatusItem`.
- `hideMainWindow(changePolicy:)`: only call `setActivationPolicy` when the current policy actually differs from the target (and only when leaving/entering `.regular` for Open Window). Initial hide and hide-while-already-accessory: **orderOut only**, no policy change.
- `showMainWindow`: `setActivationPolicy(.regular)` then `rebuildStatusItem()` (policy change still destroys items).
- `setupStatusItem`:
  - Use `NSStatusItem.squareLength` (or variable with explicit title).
  - Always set `button.title = "EEG"` (visible even if the symbol fails).
  - Prefer a common symbol (`waveform.path.ecg` / `antenna.radiowaves.left.and.right`); if present, set `image.size` to ~16×16, `isTemplate = true`, and keep the title or use image-only with configured size.
  - Keep a strong `statusItem` property (already present).
- After Flutter is up, honor `ensureStatusItem` (already exists) as a recreate path.

### 2. Dart — [`macos_menu_bar.dart`](lib/app/macos_menu_bar.dart)

- Startup: after `waitUntilReadyToShow` + `hide()`, call only `ensureStatusItem` (or a `hideWindow` that does **not** flip policy). Do **not** ask native to `setActivationPolicy(.accessory)` on every hide.
- `hideWindow`: `windowManager.hide()` then native hide **without** policy change; native already returns to accessory only when leaving `.regular` after a previous Open Window (implement that check natively).
- Keep `showWindow` calling native `showWindow` (regular policy + rebuild status item + order front).

### 3. Verify

- Kill any running `flutter_application_final_emotiv_logger` process.
- `flutter build macos --debug` and open the Debug `.app`.
- Expect: no Dock icon at launch; **visible "EEG" (or symbol) in menu bar**; click opens popover; Open Window shows Dock + window; close returns to menu-bar-only with icon still present.
