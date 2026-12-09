---
name: Fix Windows Tray Icon
overview: Replace the Flutter default tray/app glyph with EXTERNAL/icons/app-icon-black-headset.png as the overlay base, regenerate status PNG+ICO assets, and pass .ico on Windows so tray_manager 0.5.x actually paints the icon.
todos:
  - id: rebrand-base
    content: Point generator at EXTERNAL/icons/app-icon-black-headset.png; write assets/tray_icon.png+.ico and windows/runner/resources/app_icon.ico
    status: completed
  - id: gen-status
    content: Emit five tray_status_*.png and matching .ico overlays from the new base
    status: completed
  - id: dart-win-ico
    content: Windows .ico paths + tray_icon.ico fallback in desktop_tray.dart
    status: completed
  - id: pubspec-tests
    content: Register status ICOs in pubspec; update tray_icon_visual_test for platform extension
    status: completed
  - id: smoke-win
    content: Rebuild/run on Windows; confirm headset tray glyph + status badges visible
    status: completed
isProject: false
---

# Fix blank Windows tray icon + headset base branding

## Root cause

Tooltip and tray slot work (`ion — Devices found — EPOC…`), so registration is fine. After desktop status overlays, [`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart) always calls `trayManager.setIcon` with `assets/tray_status_*.png`.

On **tray_manager 0.5.3**, Windows loads the path with `LoadImage(..., IMAGE_ICON, ..., LR_LOADFROMFILE)` — that only succeeds for `.ico`. A PNG yields a null `HICON` → empty hover square. PNG tray icons only work in tray_manager **0.7+**; staying on 0.5.x means Windows must use ICO.

## Branding change

Use [`EXTERNAL/icons/app-icon-black-headset.png`](EXTERNAL/icons/app-icon-black-headset.png) (1024×1024 headset → Bluetooth → DB art) as the **application base glyph** under status overlays — replaces today’s Flutter-logo `assets/tray_icon.png` / `.ico`.

```mermaid
flowchart LR
  src["EXTERNAL/icons/app-icon-black-headset.png"]
  gen["generate_tray_status_icons.py"]
  base["assets/tray_icon.png + .ico"]
  status["tray_status_* png+ico"]
  winApp["windows/.../app_icon.ico"]
  src --> gen --> base
  gen --> status
  gen --> winApp
```

## Approach

1. Regenerate tray base + status overlays from the headset source (PNG for Linux; ICO for Windows).
2. On Windows only, `setIcon` uses `…*.ico` (and taskbar `windowManager.setIcon` the same).
3. Refresh Windows runner `app_icon.ico` from the same source so the exe/window matches.
4. Do **not** bump tray_manager; leave iOS/Android/macOS AppIcon asset catalogs for a later pass.

## Changes

### 1. Generator — [`tool/generate_tray_status_icons.py`](tool/generate_tray_status_icons.py)

- Source: `EXTERNAL/icons/app-icon-black-headset.png` (not `assets/tray_icon.png`).
- Write downscaled base: `assets/tray_icon.png` (32×32 RGBA) and `assets/tray_icon.ico` (at least 16+32; include 48/256 if easy via Pillow).
- Also write multi-size `windows/runner/resources/app_icon.ico` from the same source.
- For each status badge, composite corner overlay on the 32×32 base and emit **both** `.png` and `.ico`:
  - `tray_status_recording` / `_dim`
  - `tray_status_connected`
  - `tray_status_no_headset`
  - `tray_status_error`
- Keep badge geometry high-contrast at tray size (existing circle / triangle / X corners).

### 2. Platform path in Dart — [`lib/app/desktop_tray.dart`](lib/app/desktop_tray.dart)

- `TrayIconVisual.assetPath`: Windows → `…*.ico`, else `…*.png`.
- `_applyTrayIcon` fallback: Windows → `assets/tray_icon.ico`, else `assets/tray_icon.png`.

### 3. Register assets — [`pubspec.yaml`](pubspec.yaml)

Add the five `assets/tray_status_*.ico` entries next to the existing PNGs (`tray_icon.*` already listed).

### 4. Tests — [`test/tray_icon_visual_test.dart`](test/tray_icon_visual_test.dart)

Assert Windows vs non-Windows extensions for `assetPath` so the PNG-on-Windows regression cannot return unnoticed.

### 5. Verify

`fvm flutter run -d windows` — idle tray shows headset base + yellow triangle (not blank); window/exe uses new app icon; connect/stream still swap status ICOs.
