---
name: XDF App Polish
overview: Native XDF is already wired as an additive first-class sink beside CSV. This plan finishes app-facing integration by surfacing XDF status on the home screen and confirming the Settings toggle + session artifacts behave as an optional peer to CSV.
todos:
  - id: home-xdf-status
    content: Show xdfMessage / xdfDropped (and path if useful) on home_page alongside CSV/LSL status
    status: completed
  - id: verify-dual-output
    content: "Smoke-check Settings toggle: XDF on = recording.xdf + CSV; XDF off = CSV only"
    status: completed
isProject: false
---

# Finish XDF integration polish in the Flutter app

## Already done (no re-implementation)

XDF is already integrated as an **additive** option alongside CSV:

- Package [`packages/xdf`](packages/xdf) + app sink [`lib/sinks/xdf_sink.dart`](lib/sinks/xdf_sink.dart)
- Fan-out in [`lib/sinks/sample_hub.dart`](lib/sinks/sample_hub.dart)
- Session start/stop in [`lib/acquisition/acquisition_session.dart`](lib/acquisition/acquisition_session.dart) (writes `{sessionDir}/recording.xdf` when enabled)
- Settings: `xdfEnabled` (default **true**) in [`lib/app/settings.dart`](lib/app/settings.dart) + toggle on [`lib/app/settings_page.dart`](lib/app/settings_page.dart) (“XDF recording”)
- Live sync includes `recording.xdf` in [`lib/sessions/live_session_sync.dart`](lib/sessions/live_session_sync.dart)

CSV remains always-on when the session folder opens; XDF is independently toggleable.

## Remaining work

### 1. Surface XDF health on the home screen

[`lib/app/home_page.dart`](lib/app/home_page.dart) already shows `csvMessage` / `csvSessionPath` and LSL drop metrics, but not XDF.

- Show `health.xdfMessage` next to the CSV status lines (same style)
- Show `health.xdfDropped` in the metrics row (alongside CSV/LSL drops)
- Optionally show `health.xdfPath` basename when present

### 2. Smoke-verify dual output

- Confirm a short session with `xdfEnabled: true` produces both CSV files and `recording.xdf` under the same `session_*` folder
- Confirm `xdfEnabled: false` leaves CSV intact and skips `recording.xdf`
- Keep existing unit coverage in [`test/xdf_sink_test.dart`](test/xdf_sink_test.dart) / settings tests; add a small home/health display assertion only if there is an existing widget-test pattern for those lines

No new format toggles beyond the existing Settings switch; no CSV removal.
