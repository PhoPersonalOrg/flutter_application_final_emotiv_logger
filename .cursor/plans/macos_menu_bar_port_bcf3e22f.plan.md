---
name: macOS Menu Bar Port
overview: Enable a native macOS build that lives primarily in the menu bar (hide-on-close, no Dock icon), keeps full BLE → CSV/XDF/LSL/SMB acquisition, gates out Dropbox OAuth, and makes custom save folders (including Dropbox paths) durable under App Sandbox via security-scoped bookmarks.
todos:
  - id: menubar-window
    content: LSUIElement + AppDelegate status item + window_manager hide-on-close + Dart menu-bar helper
    status: completed
  - id: platform-guards
    content: Guard foreground_task and permission_handler; hide Dropbox UI on macOS; fix default hostname
    status: completed
  - id: secure-bookmarks
    content: macos_secure_bookmarks + entitlements; mint/resolve save-directory access across relaunch
    status: completed
  - id: build-verify
    content: "flutter build macos smoke: tray lifecycle, BLE, CSV/XDF to picked folder, no Dropbox OAuth"
    status: completed
isProject: false
---

# macOS native menu-bar logger

## Current state

The [`macos/`](macos/) runner already exists with Bluetooth, network, and user-selected file entitlements. Core acquisition already treats macOS like Darwin for BLE scan filtering in [`lib/acquisition/acquisition_session.dart`](lib/acquisition/acquisition_session.dart). CSV/XDF/LSL/SMB paths are largely desktop-capable.

Gaps that block a usable macOS app:

- [`AppDelegate`](macos/Runner/AppDelegate.swift) quits when the last window closes; no status item / tray.
- [`permission_handler`](lib/app/home_page.dart) and [`FlutterForegroundTask.initCommunicationPort()`](lib/main.dart) have no macOS plugins → startup risk.
- Dropbox OAuth (`dropbox_client`) is mobile-only; Settings/Sessions still expose it.
- Custom save directories lose sandbox access after relaunch without security-scoped bookmarks (needed so users can point at a Dropbox folder).

```mermaid
flowchart TB
  Tray[Menu bar status item] -->|Show| Window[Flutter main window]
  Window -->|Close| Hide[Hide window keep process]
  Hide --> Tray
  BLE[flutter_blue_plus Darwin] --> Hub[SampleHub]
  Hub --> CSV[CsvSink]
  Hub --> XDF[XdfSink]
  Hub --> LSL[LslSink]
  Path[User-picked folder + bookmark] --> CSV
  Path --> XDF
```

## Approach (committed choices)

- **Agent-style app**: `LSUIElement = true` (no Dock icon); process lives in the menu bar.
- **Window lifecycle**: first launch shows the window; red close button **hides** (does not quit); Quit only from the menu-bar menu (or an in-app Quit).
- **Tray stack**: `window_manager` for hide/show/prevent-close + native `NSStatusItem` in Swift (MethodChannel) for a reliable macOS menu-bar item (avoids tray package Flutter-version churn).
- **No Dropbox app API on macOS**: hide Connect/live-sync Dropbox UI; users pick any folder (e.g. `~/Dropbox/...`) as the save directory.
- **Keep App Sandbox**; add bookmark entitlement + `macos_secure_bookmarks` so that picked folder survives relaunch.

## 1. Menu bar + window lifecycle

**Native**

- [`macos/Runner/Info.plist`](macos/Runner/Info.plist): add `LSUIElement` = `true`.
- [`macos/Runner/AppDelegate.swift`](macos/Runner/AppDelegate.swift): return `false` from `applicationShouldTerminateAfterLastWindowClosed`; create `NSStatusItem` with template icon; context menu: **Show Window**, **Quit**; MethodChannel e.g. `emotiv_logger/menubar` for Dart → update tooltip / recording badge and for native → show/hide/quit callbacks.
- Add a small template PDF/PNG under `macos/Runner/Assets.xcassets` (or `assets/`) for the status item.

**Dart**

- Add `window_manager`; in [`lib/main.dart`](lib/main.dart) (macOS only): `ensureInitialized`, set prevent-close, on `onWindowClose` → `hide()` instead of destroy.
- New thin helper e.g. [`lib/app/macos_menu_bar.dart`](lib/app/macos_menu_bar.dart): init channel, wire Show/Quit, refresh tooltip from `acquisitionStateProvider` (Idle / Scanning / Connected / Recording).
- Call init from macOS branch of `main()` after `WidgetsFlutterBinding.ensureInitialized()`.

## 2. Platform guards (startup + settings)

- [`lib/main.dart`](lib/main.dart): call `FlutterForegroundTask.initCommunicationPort()` only on Android.
- [`lib/app/home_page.dart`](lib/app/home_page.dart): skip `permission_handler` on macOS; keep `BackgroundDisconnectNotifications.requestPermissions()` (already has a macOS path).
- [`lib/app/settings_page.dart`](lib/app/settings_page.dart) + [`lib/app/sessions_page.dart`](lib/app/sessions_page.dart): gate Dropbox OAuth / live App Folder sync / transfer destination behind `DropboxSync.isSupported` (already `Android || iOS`). On macOS, save-directory helper text should say users can pick a Dropbox (or any) folder for local writes.
- [`lib/app/settings.dart`](lib/app/settings.dart): default LSL hostname on macOS to something like `Mac` (or computer name at first load) instead of `iPhone`.

No change to Dropbox sync implementation beyond UI/guards — API remains mobile-only.

## 3. Durable custom save path (sandbox bookmarks)

Required so “save into Dropbox folder” works after relaunch under the existing sandbox.

- Add dependency `macos_secure_bookmarks`.
- Entitlements ([`DebugProfile.entitlements`](macos/Runner/DebugProfile.entitlements), [`Release.entitlements`](macos/Runner/Release.entitlements)): add `com.apple.security.files.bookmarks.app-scope`.
- Persist bookmark bytes alongside path (e.g. SharedPreferences key `acq.v1.saveDirectoryBookmark`) when the user picks a folder in [`DirectoryHelper.selectDirectory`](lib/directory_helper.dart) / Settings.
- On app start and before [`CsvSink.startSession`](lib/sinks/csv_sink.dart) / session library scans: resolve bookmark, `startAccessing`, refresh stale bookmarks, clear prefs if unresolvable and fall back to app documents.
- Keep existing probe → documents fallback so a broken bookmark never blocks recording.

## 4. BLE / sinks (minimal code, verify on device)

- Keep Darwin `withServices` filter; leave Android-only ATT MTU negotiation as-is initially.
- If first real headset run shows truncated 84-byte frames on macOS, extend `_negotiateLinkParameters` to also `requestMtu` when `Platform.isMacOS` (same preferred MTU as Android).
- CSV/XDF/LSL/network/SMB stay as they are; foreground service already no-ops off Android.

## 5. Build / smoke verification

- `flutter pub get` + `flutter build macos` (refreshes pods / `GeneratedPluginRegistrant`).
- Run on macOS: menu bar present, close hides, Show restores, Quit exits; BLE scan/connect; record CSV+XDF into a picked folder; relaunch and confirm same folder still writable; confirm Dropbox Connect UI absent; SMB/LSL toggles still available.

## Out of scope

- Dropbox OAuth / App Folder API on macOS.
- Login-item auto-start (can add later via `SMAppService`).
- Changing iOS/Android behavior beyond shared guards that are already platform-checked.
