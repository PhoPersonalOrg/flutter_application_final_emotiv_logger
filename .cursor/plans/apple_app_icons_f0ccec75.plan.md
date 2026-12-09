---
name: Apple App Icons
overview: Extend the existing Pillow icon generator so the same EXTERNAL/icons/app-icon-black-headset.png source that already brands Windows also overwrites the macOS and iOS AppIcon.appiconset PNGs in place—no Xcode or flutter_launcher_icons changes.
todos:
  - id: extend-generator
    content: Add macOS + iOS AppIcon resize writers to tool/generate_tray_status_icons.py (RGB, existing filenames)
    status: completed
  - id: run-generator
    content: Run generator; confirm AppIcon PNGs replaced from headset source
    status: completed
  - id: verify-apple-icons
    content: Rebuild macOS (and iOS if practical); confirm Dock/app icon shows headset art
    status: completed
isProject: false
---

# Custom macOS/iOS application icons

## Context

Windows already brands from [`EXTERNAL/icons/app-icon-black-headset.png`](EXTERNAL/icons/app-icon-black-headset.png) via [`tool/generate_tray_status_icons.py`](tool/generate_tray_status_icons.py) → [`windows/runner/resources/app_icon.ico`](windows/runner/resources/app_icon.ico). The prior Windows plan explicitly deferred Apple AppIcon catalogs.

macOS/iOS still ship Flutter placeholder PNGs under:

- [`macos/Runner/Assets.xcassets/AppIcon.appiconset/`](macos/Runner/Assets.xcassets/AppIcon.appiconset/)
- [`ios/Runner/Assets.xcassets/AppIcon.appiconset/`](ios/Runner/Assets.xcassets/AppIcon.appiconset/)

Both projects already set `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`, so replacing the PNGs is enough—no Info.plist / pbxproj edits.

```mermaid
flowchart LR
  src["EXTERNAL/icons/app-icon-black-headset.png"]
  gen["generate_tray_status_icons.py"]
  win["windows/.../app_icon.ico"]
  tray["assets/tray_*"]
  mac["macos/.../AppIcon.appiconset"]
  ios["ios/.../AppIcon.appiconset"]
  src --> gen
  gen --> win
  gen --> tray
  gen --> mac
  gen --> ios
```

## Approach

Extend the existing generator (same toolchain as Windows). Do **not** add `flutter_launcher_icons`.

### 1. Generator — [`tool/generate_tray_status_icons.py`](tool/generate_tray_status_icons.py)

Add outputs that resize the loaded source with LANCZOS into the existing filenames:

**macOS** (7 unique files → [`macos/.../AppIcon.appiconset/`](macos/Runner/Assets.xcassets/AppIcon.appiconset/)):

- `app_icon_16.png` … `app_icon_1024.png` at 16 / 32 / 64 / 128 / 256 / 512 / 1024

**iOS** (15 unique files → [`ios/.../AppIcon.appiconset/`](ios/Runner/Assets.xcassets/AppIcon.appiconset/)):

- Pixel sizes matching `Contents.json`: 20, 40, 60, 29, 58, 87, 40, 80, 120, 120, 180, 76, 152, 167, 1024
- Filenames stay `Icon-App-*` as declared today

Save Apple icons as **RGB PNG (no alpha)** — source is already opaque RGB; App Store rejects alpha on the 1024 marketing icon. Leave `Contents.json` untouched.

Call the new writers from `main()` after `write_base` so one `python tool/generate_tray_status_icons.py` regenerates Windows + tray + Apple icons.

### 2. Run generator

Execute the script (Pillow already required for Windows) and confirm macOS/iOS AppIcon PNGs grow to headset-art sizes (1024 marketing no longer ~11 KB Flutter placeholder).

### 3. Verify

- `flutter build macos --debug` (or XcodeBuildMCP on the usual Sim iPad / iPhone if checking iOS).
- On macOS: Open Window → Dock shows headset icon (agent starts with no Dock due to `LSUIElement`).
- Spot-check Finder Get Info / built `.app` icon uses the new asset catalog.

## Out of scope

- Android / web launcher icons
- Menu-bar tray glyphs (already generated into `assets/tray_*`; separate from Dock AppIcon)
- Xcode project / Info.plist changes
