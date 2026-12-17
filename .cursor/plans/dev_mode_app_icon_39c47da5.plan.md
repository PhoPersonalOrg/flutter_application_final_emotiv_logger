---
name: Dev mode app icon
overview: Use the DEV-ribbon artwork in EXTERNAL/icons/dev as the home-screen, Dock, and Windows exe icon for Debug and Profile builds. Release keeps the current headset icon.
todos:
  - id: generator-dev-icons
    content: Extend tool/generate_tray_status_icons.py to write iOS and macOS AppIconDev from EXTERNAL/icons/dev, then run it
    status: completed
  - id: apple-build-settings
    content: Point iOS and macOS Runner Debug and Profile at AppIconDev; leave Release on AppIcon
    status: completed
  - id: windows-dev-ico
    content: Add app_icon_dev.ico and select it from Runner.rc for non-Release configs
    status: completed
isProject: false
---

# Dev app icon for Debug and Profile

Debug and Profile are the dev builds. On iOS that is the separate **Emotiv Logger DEV** app (`com.PhoHale.flutterEmotivLogger.dev`, [scripts/run_dev.sh](scripts/run_dev.sh) runs `--profile`). Release stays on the current icon from [EXTERNAL/icons/app-icon-black-headset.png](EXTERNAL/icons/app-icon-black-headset.png).

Menu-bar tray glyphs under `assets/tray_*` stay on the current headset icon. They are status overlays, not the app icon.

```mermaid
flowchart LR
  devSrc["EXTERNAL/icons/dev"]
  prodSrc["EXTERNAL/icons/app-icon-black-headset.png"]
  devSrc --> devSet["AppIconDev"]
  prodSrc --> prodSet["AppIcon"]
  devSet --> debugProfile["Debug and Profile"]
  prodSet --> release["Release"]
```

## Apple catalogs

Both Xcode projects already compile the whole `Assets.xcassets` folder and select the icon with `ASSETCATALOG_COMPILER_APPICON_NAME`. Add a second set and point only the Runner target’s Debug and Profile configs at it. Release stays `AppIcon`.

- iOS: [ios/Runner.xcodeproj/project.pbxproj](ios/Runner.xcodeproj/project.pbxproj) — Debug `97C147061CF9000F007C117D` and Profile `249021D4217E4FDB00AE95B9` → `AppIconDev`
- macOS: [macos/Runner.xcodeproj/project.pbxproj](macos/Runner.xcodeproj/project.pbxproj) — Debug `33CC10FC2044A3C60003C045` and Profile `338D0CEA231458BD00FA5F75` → `AppIconDev`

New sets, copied from the existing `Contents.json` files:

- [ios/Runner/Assets.xcassets/AppIconDev.appiconset](ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json) — same 15 filenames. Those sizes are not in the dev folder, so resize [EXTERNAL/icons/dev/app-icon-black-headset-1024.png](EXTERNAL/icons/dev/app-icon-black-headset-1024.png).
- [macos/Runner/Assets.xcassets/AppIconDev.appiconset](macos/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json) — copy the pre-sized dev PNGs (16, 32, 64, 128, 256, 512, 1024) onto `app_icon_*.png`. Do not resample those from the 1024.

Flatten both to opaque RGB the same way [tool/generate_tray_status_icons.py](tool/generate_tray_status_icons.py) already does for the prod catalogs. iOS rejects transparent app icons, and the current prod icons are already flattened (transparent pixels become black). The provided `.icns` is the same artwork; the asset catalog remains the icon the app actually uses (`CFBundleIconFile` is empty).

Extend that generator so one run refreshes `AppIconDev` from `EXTERNAL/icons/dev` and still writes the prod `AppIcon` and tray icons from the original source. Then run it.

macOS Debug, Profile, and Release share `com.PhoHale.EmotivAcqLogger`, so the Dock shows whichever configuration was built last. iOS can show both icons at once because the bundle IDs differ.

## Windows exe icon

[windows/runner/Runner.rc](windows/runner/Runner.rc) always embeds `resources\app_icon.ico`. Copy [EXTERNAL/icons/dev/app-icon-black-headset.ico](EXTERNAL/icons/dev/app-icon-black-headset.ico) to `windows/runner/resources/app_icon_dev.ico` and select it unless the config is Release:

```rc
#ifdef USE_DEV_ICON
IDI_APP_ICON ICON "resources\\app_icon_dev.ico"
#else
IDI_APP_ICON ICON "resources\\app_icon.ico"
#endif
```

In [windows/runner/CMakeLists.txt](windows/runner/CMakeLists.txt), add a per-config definition on the runner target only (not `APPLY_STANDARD_SETTINGS`, which plugins inherit):

```cmake
target_compile_definitions(${BINARY_NAME} PRIVATE "$<$<NOT:$<CONFIG:Release>>:USE_DEV_ICON>")
```

Debug and Profile (including `flutter run --profile`) get the DEV icon. Release keeps `app_icon.ico`.
