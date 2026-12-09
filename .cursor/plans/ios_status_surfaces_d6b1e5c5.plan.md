---
name: iOS status surfaces
overview: Add optional iOS WidgetKit + Live Activity status surfaces that mirror coarse tray state, with a hard rule that all visuals (widgets, Live Activities, in-app charts) stay off the acquisition/storage hot path so full-rate capture remains reliable.
todos:
  - id: extract-status-visual
    content: Extract StatusVisual mapping from desktop_tray for shared reuse + tests
    status: pending
  - id: dart-bridge
    content: Add fingerprint Provider + IosStatusSurfacesController; async/unawaited platform I/O only on real transitions; wire from RootShell without SampleHub
    status: pending
  - id: native-extension
    content: Add StatusWidgets Widget Extension (home screen + Live Activity), App Group, NSSupportsLiveActivities
    status: pending
  - id: acquisition-isolation
    content: Encode acquisition-first invariants (no hub subscribe, no await on hot path, soft-fail); document chart coalescing stays ≤20 Hz
    status: pending
  - id: verify-ios
    content: Unit-test lifecycle/fingerprint; smoke-build on iPhone 17 Pro; confirm transition-only App Group writes and no new sink drops under streaming
    status: pending
isProject: false
---

# iOS WidgetKit + Live Activity status surfaces

## Priority (non-negotiable)

**Correct, reliable, full-rate acquisition and storage are the core product.** In-app charts, home-screen widgets, Live Activities, tray/menubar, and notifications are optional niceties. They must never steal CPU, block the UI isolate’s acquisition work, backpressure BLE decode, or compete with CSV/XDF/LSL sinks for queue capacity.

Concrete invariants for this work (and for existing plot code we must not regress):

1. **Never subscribe status surfaces to [`SampleHub`](lib/sinks/sample_hub.dart).** Hub `uiAvailable` is for the EEG plot only; sinks remain first-class (`offerFirstClass`); UI stays drop-oldest.
2. **Never put WidgetKit / ActivityKit / App Group I/O on the decode path.** No awaits inside `_onDecodeResult`, sink drains, or anything called per packet.
3. **Wake visual bridges only on coarse FSM fingerprints**, not on every `AcquisitionStreaming` health emit (~128 Hz today).
4. **Platform channel work is fire-and-forget** (`unawaited`) after a fingerprint change; failures log and soft-fail — never throw into acquisition or cancel a session.
5. **In-app charts stay coalesced** at the existing ≤20 Hz path in [`liveEegPlotProvider`](lib/app/providers.dart) / `SampleHub` UI queue. Do not raise plot rate, add extra hub consumers, or make Home rebuild harder for the sake of widgets.
6. If a visual feature cannot be made cheap, **cut or defer it** rather than risk drops / jitter in capture.

## Scope (locked)

- **Platforms:** iOS only — home-screen widget **and** Live Activity / Dynamic Island
- **Content:** tray parity — visual states `noHeadset` / `connected` / `recording` / `error`, plus `label` and optional `deviceName`
- **Cadence:** publish only when a coarse fingerprint changes (FSM transition / device name / label), never on packet-rate `AcquisitionHealth` updates
- **Out of scope:** Android widgets, macOS widgets, live Hz/battery/packet counters, interactive Start/Stop from the widget, any change that increases plot or hub load

## Architecture

```mermaid
flowchart TB
  Decode[DecodePipeline per packet]
  Hub[SampleHub]
  Sinks[CSV XDF LSL first-class]
  Plot["EEG plot ≤20 Hz coalesced"]
  FSM[AcquisitionState emits]
  Fp["statusFingerprintProvider\nvisual|label|deviceName"]
  Bridge[IosStatusSurfacesController]
  AG["App Group UserDefaults"]
  HW[Home screen widget]
  LA[Live Activity]
  Decode --> Hub
  Hub --> Sinks
  Hub -->|"ui drop-oldest"| Plot
  Decode --> FSM
  FSM --> Fp
  Fp -->|"notify only on change"| Bridge
  Bridge -->|"unawaited save/update"| AG
  Bridge -->|"unawaited create/update/end"| LA
  AG --> HW
```

Desktop menubar/tray stays unchanged. Mobile gets a sibling bridge gated to iOS. Charts and widgets are parallel side paths; acquisition ownership stays in [`AcquisitionSession`](lib/acquisition/acquisition_session.dart) + sinks.

## Acquisition isolation (how we keep capture fast)

Today [`acquisitionStateProvider`](lib/app/providers.dart) can emit on every decoded EEG packet while streaming. A naive `ref.listen(acquisitionStateProvider, …)` would still invoke Dart on every tick even with an early return.

**Required pattern:**

- Add a pure helper `statusFingerprint(AcquisitionState) → String` (`'${visual}|${label}|$deviceName'`).
- Expose a Riverpod `select` (or dedicated provider) so listeners **only fire when the fingerprint string changes**.
- Controller methods that touch `home_widget` / `live_activities` must be `async` and called with `unawaited(...)` from the listener; never `await` them from acquisition code.
- Do not pass full `AcquisitionHealth` into the widget bridge.
- Do not call `HomeWidget.updateWidget` / ActivityKit update on a timer or from the plot controller.

Existing chart isolation to preserve (do not regress):

- [`SampleHub`](lib/sinks/sample_hub.dart): CSV/XDF/LSL first-class queues; UI/network drop-oldest, never backpressure acquisition
- [`LiveEegPlot`](lib/app/providers.dart): `_frameInterval = 50ms` (20 Hz max) coalesce before notifying UI

## Dart changes

### 1. Share status visual mapping

Move [`TrayIconVisual`](lib/app/desktop_tray.dart) (+ `fromAcquisition`) into a small domain type, e.g. [`lib/domain/status_visual.dart`](lib/domain/status_visual.dart), so mobile does not import tray/window packages. Keep `TrayIconVisual` as a typedef/export or thin wrapper so existing desktop + [`test/tray_icon_visual_test.dart`](test/tray_icon_visual_test.dart) keep working. Put `statusFingerprint` / device-name extraction next to it (pure, sync, allocation-light).

### 2. `IosStatusSurfacesController`

New file e.g. [`lib/app/ios_status_surfaces.dart`](lib/app/ios_status_surfaces.dart):

- Gate with `!kIsWeb && Platform.isIOS`
- Init once: App Group `group.com.PhoHale.flutterEmotivLogger` via `home_widget` + `live_activities`
- `syncFromAcquisitionState` only invoked on fingerprint change:
  - Write keys: `statusVisual`, `statusLabel`, `deviceName`
  - `unawaited(HomeWidget.updateWidget(...))`
  - Live Activity lifecycle (also unawaited):
    - **Start** when entering an active session: `Connecting` | `Preparing` | `Streaming` | `Reconnecting`
    - **Update** on fingerprint changes while active
    - **End** when returning to `Idle` / `Scanning` / `Stopping`→idle path, or after terminal `Failed` (publish error snapshot once, then end)
- Catch all platform errors; log; never rethrow into Riverpod/acquisition
- No `SampleHub` import; no timers tied to EEG rate

### 3. Wire from `RootShell`

In [`lib/app/root_shell.dart`](lib/app/root_shell.dart), listen to the **fingerprint-selected** value (not raw `acquisitionStateProvider` equality):

```dart
if (isIosStatusSurfacesPlatform) {
  ref.listen(statusFingerprintProvider, (prev, next) {
    // next carries the snapshot needed for sync; platform I/O is unawaited inside
    IosStatusSurfacesController.instance.syncFromSnapshot(next);
  });
}
```

Home-screen widget remains optional by OS (user adds it). Live Activity only appears during an active session. Neither is required for recording to succeed.

### 4. Dependencies

Add to [`pubspec.yaml`](pubspec.yaml):

- `home_widget` — App Group writes + `WidgetCenter` reload
- `live_activities` — ActivityKit create/update/end from Dart

## Native iOS

### Widget Extension target

Create Xcode Widget Extension (suggested name `StatusWidgets`) under `ios/StatusWidgets/`:

- Bundle id: `com.PhoHale.flutterEmotivLogger.StatusWidgets`
- Same App Group as Runner: `group.com.PhoHale.flutterEmotivLogger` (already on [`ios/Runner/Runner.entitlements`](ios/Runner/Runner.entitlements))
- Extension deployment target **16.1+** (Live Activities). Runner can stay at 15.0; package APIs no-op when unavailable
- Enable **Include Live Activity** in the extension template
- Extension process is separate from the app — keep widget UI trivial (static SwiftUI, no networking, no heavy assets) so the extension itself stays cheap when the system snapshots it

### Home-screen widget (WidgetKit)

Small (and optionally medium) SwiftUI widget:

- Read App Group `UserDefaults` keys written by Flutter
- Show color/icon by `statusVisual` + `statusLabel` + `deviceName`
- Timeline provider reloads only when Flutter calls `updateWidget` (no polling / no frequent timelines)
- Visual language aligned with tray assets (recording red, error amber/red, connected green/blue, idle muted)

### Live Activity + Dynamic Island

Follow `live_activities` contract exactly:

- Attributes type named **`LiveActivitiesAppAttributes`**
- `NSSupportsLiveActivities` = true in Runner [`Info.plist`](ios/Runner/Info.plist) and the extension Info.plist
- Compact Dynamic Island: recording/error glyph + short label
- Expanded: label + device name
- Lock-screen banner: same coarse fields
- Updates only on FSM fingerprint changes (seconds/minutes apart), not continuous animation tied to EEG

Push Notifications capability is only needed for remote ActivityKit push updates; **omit for now**.

### Entitlements / signing

- Add App Groups to the extension entitlements file
- Confirm both targets share `group.com.PhoHale.flutterEmotivLogger`
- Extension must be embedded in the Runner application target

## Tests

- Unit-test fingerprint equality (health-only state copies must not change fingerprint)
- Unit-test “active session” helpers (when to create vs end Live Activity) without platform channels
- Keep / retarget existing `TrayIconVisual` mapping tests to the shared `StatusVisual` type

## Verification

- Cold start Idle → home widget shows no-headset/Idle after first sync
- Scan → Connect → Preparing → Streaming: widget updates only on transitions; Live Activity appears once session is active and shows Recording while streaming
- Reconnect/Failed: Error visual on both surfaces; LA ends when back to Idle
- While streaming: App Group / ActivityKit APIs are **not** invoked per packet (assert via fingerprint unit tests + debug counter in controller)
- Streaming with widget + LA enabled: no increase in CSV/XDF/LSL drop counters vs baseline; plot remains ≤20 Hz
- Build/run on Sim iPhone 17 Pro (`E884CA5F-6395-47DE-9E0D-FEC64F87C57D`) for WidgetKit + Live Activity preview where supported
- If Live Activities or widgets misbehave under load, disable that surface — never slow sinks or raise acquisition emit cost to “fix” visuals
