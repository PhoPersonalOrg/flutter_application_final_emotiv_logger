## Learned User Preferences

- Reliable full-rate headset acquisition and durable storage are the core product; live plots, widgets, and other visuals must stay optional and must not starve collection or recording.
- Keep a shippable iOS install for data collection separate from debug/test builds (distinct bundle IDs / apps); prefer dedicated scripts for building the DEV app versus the release/prod app.
- When a compile-time feature flag disables a capability, the matching settings control should show disabled, be greyed out, and not be changeable.
- Workspace Build/Run/Debug/Release actions should run terminal scripts (not the Flutter VS Code extension), honor the selected device dropdown, and pass required `.env` the same way as `scripts/run_release.sh`.
- Prefer reusing recent session context for recurring UI/plot bugs instead of rediscovering the same fix via git history.
- Flutter XDF (and LSL outlet) StreamHeaders should be feature-complete with `emotiv-lsl` / `phopylslhelper` EasyTimeSync metadata so PhoOfflineEEG and other downstream readers accept them like LabRecorder captures.
- On macOS the app should keep a menu-bar icon (with a compact popover for status/quick actions); the full Dock window is secondary and close/minimize should hide into the menu bar, not quit.
- Recording Split (alongside Stop) should cut both `.csv` and `.xdf` and apply on all platforms.
- Crash mid-recording should leave usable files via incremental flush, or allow completion/repair on next launch even if the tail is lost.

## Learned Workspace Facts

- Package `flutter_emotiv_logger`: Flutter Emotiv EPOC logger with BLE acquisition, CSV/XDF sinks, optional LSL outlets, sessions/Dropbox sync, and live EEG/CQ plots.
- iOS Debug/Profile use `com.PhoHale.flutterEmotivLogger.dev` / "Emotiv Logger DEV" (plus in-app DEV banner when not release); Release uses `com.PhoHale.flutterEmotivLogger` / "Flutter Emotiv Logger".
- Compile-time gates live in `lib/acquisition/acquisition_feature_flags.dart` (xdf, lsl, liveSync, gps, backgroundDisconnectAlert, livePlots); UI toggles must respect them.
- Shared emotiv-lsl-parity StreamInfo/desc builders live under `lib/sinks/` (e.g. `emotiv_lsl_outlet_meta.dart`) for XDF headers and LSL outlets.
- Local release/version helpers: `scripts/run_release.sh`, `scripts/bump_version.sh`, `scripts/codemagic_bump_build_number.sh`.
- Sibling references the user expects parity with: `emotiv-lsl`, `phopylslhelper`, and PhoOfflineEEG XDF consumers.
- Custom app icon source: `EXTERNAL/icons/app-icon-black-headset.png` (Windows already; macOS/iOS aligned to the same asset).
- Background disconnect alerts (when enabled) notify only if the headset stays disconnected >~3s while the app is backgrounded.
- Vendored/local LSL support lives under `packages/liblsl`; XDF writing is implemented in-app rather than only via LabRecorder.
- DEV and release Dropbox apps are both App-folder scoped (`DROPBOX_DEV_APP_KEY` / `DROPBOX_APP_KEY`). Upload paths are relative to the app folder on both; iOS Debug/Profile xcconfig and the Android dev URL scheme must match the DEV key.
