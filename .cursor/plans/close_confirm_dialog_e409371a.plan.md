---
name: Close Confirm Dialog
overview: When the user clicks the window close button on desktop (macOS/Windows/Linux), show a dialog offering Minimize to Tray (default) or Quit, instead of silently hiding to tray.
todos:
  - id: navigator-key
    content: Add appNavigatorKey and wire MaterialApp in main.dart
    status: completed
  - id: close-dialog
    content: Implement onWindowClose Quit vs Minimize to Tray dialog with re-entrancy guard in desktop_tray.dart
    status: completed
isProject: false
---

# Close button: Quit vs Minimize to Tray

## Current behavior

[`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart) already uses `windowManager.setPreventClose(true)` and:

```423:426:lib/app/desktop_tray.dart
  void onWindowClose() {
    unawaited(hideWindow());
  }
```

Close never quits; it always minimizes to tray with no prompt. Tray **Quit** still exits via `_quit()`.

## Approach

Intercept `onWindowClose` with a Material dialog (same style as existing `AlertDialog`s in sessions). Apply on all desktop tray hosts (`isDesktopTrayPlatform`), including macOS, so close behavior is consistent.

**Dialog**
- Title: e.g. `Close Emotiv Acquisition`
- Body: short line that the app can keep running in the system tray / menu bar
- Actions (left → right):
  - `Quit` — text button → `_quit()`
  - `Minimize to Tray` — **FilledButton** (default / primary) → `hideWindow()`
- Barrier dismiss / Escape → cancel (window stays open); no third labeled button required

**Context without a widget**
- Add a root `GlobalKey<NavigatorState>` (e.g. `appNavigatorKey` in [`lib/main.dart`](lib/main.dart) or next to the tray controller)
- Wire `MaterialApp(navigatorKey: appNavigatorKey, ...)`
- From `onWindowClose`, `showDialog` via `appNavigatorKey.currentContext` after ensuring the window is visible/focused (needed if somehow closed while odd state)

**Re-entrancy**
- Guard with `_closePromptOpen` so repeated close clicks do not stack dialogs

```mermaid
flowchart TD
  closeBtn[Window close clicked]
  prevent[setPreventClose already true]
  dialog[Show Quit vs Minimize dialog]
  cancel[Dismiss: keep window]
  minimize[Minimize to Tray: hideWindow]
  quit[Quit: destroy tray and window]
  closeBtn --> prevent --> dialog
  dialog --> cancel
  dialog --> minimize
  dialog --> quit
```

## Files

| File | Change |
|------|--------|
| [`lib/main.dart`](lib/main.dart) | Expose/attach `navigatorKey` on `MaterialApp` |
| [`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart) | Replace silent `hideWindow()` in `onWindowClose` with dialog → minimize / quit; re-entrancy guard |

No changes to tray menu Quit (still exits immediately). No persistence of “always minimize” preference in this pass.