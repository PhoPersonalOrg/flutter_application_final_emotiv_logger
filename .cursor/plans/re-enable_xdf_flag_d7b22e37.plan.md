---
name: Re-enable XDF flag
overview: Re-enable XDF via AcquisitionFeatureFlags, and grey out Settings/Bookmarks toggles for any feature flag that remains off so the UI cannot look enabled while acquisition ignores it.
todos:
  - id: flip-xdf-flag
    content: Set AcquisitionFeatureFlags.xdf = true in acquisition_feature_flags.dart
    status: completed
  - id: gate-settings-toggles
    content: Grey out Settings LSL/XDF/Dropbox live-sync switches when their feature flags are false; force value off and onChanged null
    status: completed
  - id: gate-bookmarks-livesync
    content: Grey out Bookmarks “Live sync while recording” when AcquisitionFeatureFlags.liveSync is false
    status: completed
isProject: false
---

# Re-enable XDF + honest feature-flag UI

## Cause

[`AcquisitionFeatureFlags.xdf`](lib/acquisition/acquisition_feature_flags.dart) is `false` (iOS prepare-hang rollback). Prepare always takes the else branch in [`acquisition_session.dart`](lib/acquisition/acquisition_session.dart) (~655–685) and sets `xdfMessage` to **"XDF temporarily disabled"**, ignoring Settings `xdfEnabled`. The Settings switches do not reflect that override.

## 1. Re-enable XDF

In [`lib/acquisition/acquisition_feature_flags.dart`](lib/acquisition/acquisition_feature_flags.dart):

```dart
static const bool xdf = true;
```

Leave `lsl`, `liveSync`, `gps`, and `backgroundDisconnectAlert` as `false`. Prepare/split already gate on `AcquisitionFeatureFlags.xdf && _settings.xdfEnabled` with a 5s XDF timeout.

## 2. Grey out GUI when a flag is off

For each settings control that maps to a feature flag: if the flag is `false`, force the switch **off**, set `onChanged: null` (Material greys it out), and note temporary unavailability in the subtitle. When the flag is `true`, keep today’s behavior (user can toggle prefs).

| Flag | GUI control | File |
|------|-------------|------|
| `xdf` | “XDF recording” | [`settings_page.dart`](lib/app/settings_page.dart) ~229–237 |
| `lsl` | “LSL outlet” + Hostname field | [`settings_page.dart`](lib/app/settings_page.dart) ~213–228 |
| `liveSync` | Dropbox “Live sync while recording” | [`settings_page.dart`](lib/app/settings_page.dart) ~272–284 |
| `liveSync` | Bookmark “Live sync while recording” | [`bookmarks_page.dart`](lib/app/bookmarks_page.dart) ~494–504 |

Pattern for a switch (example XDF; same for LSL / live sync):

```dart
SwitchListTile(
  title: const Text('XDF recording'),
  subtitle: Text(
    AcquisitionFeatureFlags.xdf
        ? 'Write LabRecorder-compatible recording.xdf in the session folder'
        : 'Temporarily unavailable',
  ),
  value: AcquisitionFeatureFlags.xdf && _draft.xdfEnabled,
  onChanged: AcquisitionFeatureFlags.xdf
      ? (v) => setState(() => _draft = _draft.copyWith(xdfEnabled: v))
      : null,
)
```

LSL Hostname: `enabled: AcquisitionFeatureFlags.lsl && _draft.lslEnabled`.

Dropbox / bookmark live-sync: AND the existing `linked` / `_rememberPassword` gates with `AcquisitionFeatureFlags.liveSync`.

**No Settings UI** for `gps` or `backgroundDisconnectAlert` (no user toggles today) — leave those alone.

Do not rewrite prefs on load when a flag is off; display-forced `false` is enough so saved prefs return when a flag is flipped back on.

## Expected behavior

- XDF flag on + checkbox on → XDF starts; health OK / path (or real `XDF unavailable: …`).
- XDF checkbox off → `"XDF disabled in settings"`.
- LSL / live-sync flags still off → their switches show **off**, greyed, not tappable; subtitle says temporarily unavailable.
- `"XDF temporarily disabled"` only if `AcquisitionFeatureFlags.xdf` is flipped off again.

## Smoke check (after you approve execution)

On iOS: enable XDF in Settings (interactive), connect, confirm Streaming and `recording.xdf` in the session folder. Confirm LSL and live-sync toggles stay greyed off.
