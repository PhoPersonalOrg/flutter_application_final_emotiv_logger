---
name: Desktop system hostname
overview: Replace the hardcoded desktop LSL hostname defaults (`Windows` / `Mac` / `Linux`) with the real system hostname from `Platform.localHostname`, including a light migration for already-persisted sentinel values.
todos:
  - id: update-platform-default
    content: Make platformDefaultHostname use Platform.localHostname on Win/macOS/Linux with OS-label fallback
    status: completed
  - id: migrate-sentinels
    content: Treat stored Windows/Mac/Linux sentinel hostnames as unset in AppSettingsRepository.load
    status: completed
  - id: tests
    content: Extend app settings tests for desktop default / sentinel migration
    status: completed
isProject: false
---

# Use real system hostname on desktop

## Problem

[`lib/app/settings.dart`](lib/app/settings.dart) resolves the unset hostname via a sync getter that returns OS labels, not the machine name:

```70:76:lib/app/settings.dart
  static String get platformDefaultHostname {
    if (Platform.isMacOS) return 'Mac';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isLinux) return 'Linux';
    return defaultHostname;
  }
```

That value feeds prefs load/save, the Settings field hint/empty fallback in [`lib/app/settings_page.dart`](lib/app/settings_page.dart), and thus LSL/XDF outlet `<hostname>`.

[`lib/sinks/recorder_identity.dart`](lib/sinks/recorder_identity.dart) already knows how to read a real name (`device_info_plus` `computerName` / `Platform.localHostname`), but Settings does not reuse it.

## Approach

Keep `platformDefaultHostname` **synchronous** (Settings UI + save paths need a sync value) and resolve desktop defaults with `Platform.localHostname` (Dart’s wrapper around `gethostname()`):

1. On Windows / macOS / Linux: trim `Platform.localHostname`; if non-empty and not `localhost`, use it.
2. Otherwise fall back to the existing OS labels (`Windows` / `Mac` / `Linux`) so behavior stays defined if lookup fails.
3. Leave mobile default as `iPhone` (`defaultHostname`).

Treat previously saved sentinel defaults as unset on load so existing installs pick up the real hostname without a manual Settings clear:

- If stored hostname is exactly `Windows`, `Mac`, or `Linux` **and** matches the current platform’s old default, load `platformDefaultHostname` instead (same as empty/missing).
- Do **not** overwrite custom user hostnames.

No new packages; `device_info_plus` is unnecessary here because the user asked for system hostname, not the friendly computer display name.

```mermaid
flowchart TD
  load[AppSettingsRepository.load]
  raw{prefs hostname empty or sentinel?}
  local[Platform.localHostname]
  ok{non-empty and not localhost?}
  fallback[Windows / Mac / Linux]
  stored[use stored hostname]
  load --> raw
  raw -->|yes| local
  raw -->|no| stored
  local --> ok
  ok -->|yes| useHost[use hostname]
  ok -->|no| fallback
```

## Files to change

- [`lib/app/settings.dart`](lib/app/settings.dart)
  - Rewrite `platformDefaultHostname` to prefer `Platform.localHostname` on desktop.
  - In `load()`, treat platform sentinel values as empty so they resolve through the new getter.
- [`test/app_settings_test.dart`](test/app_settings_test.dart) (and/or a small focused unit test)
  - Assert desktop default is not the bare OS label when `Platform.localHostname` is usable (or at least that load migrates sentinel → resolved default).
  - Keep existing mobile/`defaultHostname` const constructor expectation intact.

Call sites in [`lib/app/settings_page.dart`](lib/app/settings_page.dart) already use `AppSettings.platformDefaultHostname` for hint + empty apply; they pick this up with no UI change. LSL/XDF keep using `settings.hostname` from the repository.

## Out of scope

- Changing `resolveLslHostname`’s last-resort `'iPhone'` fallback in [`lib/sinks/lsl_sink.dart`](lib/sinks/lsl_sink.dart) (only hits when callers pass empty; Settings will supply a real value).
- Changing `RecorderIdentity.deviceId` resolution (already uses computer name / hostname).
