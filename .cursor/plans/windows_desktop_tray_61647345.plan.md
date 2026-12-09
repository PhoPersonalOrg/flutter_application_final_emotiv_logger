---
name: Windows Desktop Tray
overview: Port macOS menu-bar agent behavior to Windows and Linux with one shared Dart tray/window stack (`window_manager` + `tray_manager`), while leaving the working macOS MethodChannel + Swift path intact.
todos:
  - id: deps-asset
    content: Add tray_manager + shared tray icon asset(s) (PNG for Linux/Windows; ICO fallback on Windows if needed)
    status: completed
  - id: desktop-tray
    content: Implement DesktopTrayController with macOS MethodChannel backend + shared Windows/Linux tray_manager backend (hide/show/skip-taskbar/menu)
    status: completed
  - id: wire-main-shell
    content: Wire main.dart + root_shell.dart via isDesktopTrayPlatform (macOS | Windows | Linux)
    status: completed
  - id: desktop-polish
    content: Brand Windows + Linux runners; skip permission_handler on desktop; enable disconnect notifications on Windows/Linux
    status: completed
  - id: verify-run
    content: Pub get; smoke-test Windows tray/window lifecycle; confirm Linux shares same Dart path (run on Linux if available)
    status: completed
isProject: false
---

# Windows + Linux Desktop Tray + Main Window

## Current baseline

macOS is a tray-first agent: [`lib/app/macos_menu_bar.dart`](lib/app/macos_menu_bar.dart) + native `NSStatusItem`/`NSPopover` over channel `emotiv_logger/menubar`. Window starts hidden; close hides (does not quit); popover drives Scan/Stop/Reconnect/Split/Open Window/Quit.

Windows and Linux today are **stock** Flutter runners ([`windows/runner/main.cpp`](windows/runner/main.cpp), [`linux/runner/my_application.cc`](linux/runner/my_application.cc)) with **no tray**. `window_manager` is already a dependency but only initialized under `Platform.isMacOS` in [`lib/main.dart`](lib/main.dart) / [`lib/app/root_shell.dart`](lib/app/root_shell.dart). Core acquisition already targets desktop (hostname defaults include Windows/Linux in [`lib/app/settings.dart`](lib/app/settings.dart)).

```mermaid
flowchart LR
  subgraph macos [macOS]
    DartMac[DesktopTrayController macOS]
    WM1[window_manager]
    Native[AppDelegate NSStatusItem]
    DartMac --> WM1
    DartMac --> Native
  end
  subgraph trayDesktop [Windows and Linux shared]
    DartShared[DesktopTrayController trayDesktop]
    WM2[window_manager]
    Tray[tray_manager]
    DartShared --> WM2
    DartShared --> Tray
  end
```

## Chosen approach

**One shared Dart backend for Windows + Linux** via `tray_manager` + existing `window_manager`. Do **not** write platform-native tray C++/GTK code. Keep macOS on its proven MethodChannel + Swift path.

Gate helper (used everywhere instead of listing OSes ad hoc):

```dart
bool get isDesktopTrayPlatform =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

bool get usesPackageTray =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux);
```

Package-tray UX (Windows + Linux):

- System-tray **context menu** with the same actions as the macOS popover, plus a **tooltip** from acquisition state.
- Left-click / “Open Window” → show + focus main window.
- Close button → hide to tray + `setSkipTaskbar(true)` (safe on Win/Linux; still unused on macOS).
- Startup matches macOS: **start hidden**, tray visible, process keeps running.
- Quit → destroy window / exit so the process ends.

Linux note: StatusNotifierItem / AppIndicator needs a desktop environment with tray support; same Dart code path as Windows. Prefer a **PNG** tray asset for Linux (and Windows if `tray_manager` accepts it); keep `.ico` only if Windows requires it at runtime.

## Implementation steps

### 1. Dependency + tray asset

- Add `tray_manager` to [`pubspec.yaml`](pubspec.yaml).
- Add shared asset(s), e.g. `assets/tray_icon.png` (16/32px), optionally `assets/tray_icon.ico` for Windows; register under `flutter.assets`. Source from [`windows/runner/resources/app_icon.ico`](windows/runner/resources/app_icon.ico) / app icons.
- Controller picks icon path by platform (`Platform.isWindows` → `.ico` if present, else PNG; Linux → PNG).

### 2. Shared desktop tray controller

Introduce [`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart) as the single entry used by `main` / `root_shell`:

- **Public API**: `ensureInitialized()`, `attachSession()`, `syncFromAcquisitionState()`, `showWindow()`, `hideWindow()`, `dispose()`.
- **macOS branch**: keep current MethodChannel + `window_manager` logic (fold from [`macos_menu_bar.dart`](lib/app/macos_menu_bar.dart); re-export or delete after call-site update).
- **Windows + Linux shared branch** (`usesPackageTray`):
  - `windowManager.ensureInitialized()` with same `WindowOptions` (title `Emotiv Acquisition`, size 1100×760, min 720×520).
  - `setPreventClose(true)` + initial `hide()` + `setSkipTaskbar(true)`.
  - `trayManager.setIcon` / `setToolTip` / `setContextMenu` with items:
    - Disabled status line (label / device / Hz when useful)
    - Scan | Stop scan (from `canScan` / `scanning`)
    - Reconnect (when `canReconnect`)
    - Stop (when `streaming`)
    - Split (when `canSplit`)
    - separator
    - Open Window
    - Quit → destroy window / `exit(0)`
  - Rebuild menu + tooltip inside `syncFromAcquisitionState` (reuse the same status field computation already used for macOS `setStatus`).
  - Tray left-click / Open Window → `showWindow()` (`setSkipTaskbar(false)`, `show`, `focus`).
  - `onWindowClose` → `hideWindow()` (hide + skip taskbar), never quit.
  - Implement `TrayListener` once for both OSes—no `if (Windows)` / `if (Linux)` splits inside menu handlers.

Wire call sites with `isDesktopTrayPlatform`:

- [`lib/main.dart`](lib/main.dart): init when `isDesktopTrayPlatform`.
- [`lib/app/root_shell.dart`](lib/app/root_shell.dart): `attachSession` + `ref.listen` → `syncFromAcquisitionState` when `isDesktopTrayPlatform`.

### 3. Desktop polish (Windows + Linux)

- **Branding**
  - Windows: [`windows/runner/main.cpp`](windows/runner/main.cpp), [`windows/runner/Runner.rc`](windows/runner/Runner.rc) → title / `ProductName` / `FileDescription` `Emotiv Acquisition`; `CompanyName` `Pho Hale` (leave `BINARY_NAME` unchanged).
  - Linux: [`linux/runner/my_application.cc`](linux/runner/my_application.cc) window title / application id strings → `Emotiv Acquisition` where currently scaffold defaults.
- **Permissions**: in [`lib/app/home_page.dart`](lib/app/home_page.dart), skip the Android-style `permission_handler` batch on **all desktop** (`Platform.isMacOS || Platform.isWindows || Platform.isLinux`).
- **Disconnect toasts**: extend `_supportsPlatform` in [`lib/acquisition/background_disconnect_notifications.dart`](lib/acquisition/background_disconnect_notifications.dart) to include Windows **and** Linux so alerts work while tray-hidden.
- **Scripts / docs**: note `flutter run -d windows` / `-d linux` (and `run_release.ps1` / `.sh` `@args` / `"$@"` pass-through) in a one-line README Setup note.

Out of scope (intentional desktop gaps): Dropbox OAuth (mobile-only), macOS secure bookmarks, Android foreground service. Do not reimplement macOS native popover on Win/Linux.

### 4. Verify

- `fvm flutter pub get`
- Primary smoke on this machine: `fvm flutter run -d windows` — tray icon; start hidden; Open Window; close → tray only; menu actions; Quit exits; acquisition continues while hidden.
- Linux: same Dart path; run `fvm flutter run -d linux` when a Linux target is available (WSL/VM/native). If not available in-session, still land the shared code so Linux works without a second implementation pass.

## Key files

| File | Change |
|------|--------|
| [`pubspec.yaml`](pubspec.yaml) | `tray_manager` + tray asset(s) |
| [`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart) | Shared controller: macOS channel + Win/Linux `tray_manager` |
| [`lib/app/macos_menu_bar.dart`](lib/app/macos_menu_bar.dart) | Fold into / re-export from desktop_tray |
| [`lib/main.dart`](lib/main.dart), [`lib/app/root_shell.dart`](lib/app/root_shell.dart) | `isDesktopTrayPlatform` init/sync |
| [`windows/runner/main.cpp`](windows/runner/main.cpp), [`Runner.rc`](windows/runner/Runner.rc) | Windows branding |
| [`linux/runner/my_application.cc`](linux/runner/my_application.cc) | Linux branding |
| [`lib/app/home_page.dart`](lib/app/home_page.dart), [`background_disconnect_notifications.dart`](lib/acquisition/background_disconnect_notifications.dart) | Desktop gates |
