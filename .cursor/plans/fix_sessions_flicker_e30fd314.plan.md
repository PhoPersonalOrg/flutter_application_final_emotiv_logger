---
name: Fix sessions flicker
overview: Stop the Sessions tab from rebuilding on every acquisition health tick. Watch only the active CSV path (not full AcquisitionState), and keep prior list data visible across reloads so the UI does not flash.
todos:
  - id: narrow-watch
    content: Select only activeCsvSessionPath in SessionListNotifier instead of full acquisitionStateProvider
    status: completed
  - id: skip-loading-keys
    content: Add skipLoadingOnReload on SessionsPage.when and ValueKey(path) on ListTiles
    status: completed
isProject: false
---

# Fix Sessions tab flicker during recording

## Root cause

[`SessionListNotifier`](lib/app/providers.dart) currently does:

```dart
ref.watch(acquisitionStateProvider);
```

During streaming, [`AcquisitionSession._onDecodeResult`](lib/acquisition/acquisition_session.dart) updates packet counters and calls `_refreshStreamingHealth()` → `_emit(...)` on **every decoded EEG/motion packet** (~128 Hz).

That re-runs `SessionListNotifier.build()`, which:
1. Puts `sessionListProvider` into `AsyncLoading` again
2. Re-scans the save directory via [`SessionLibrary.listSessions`](lib/sessions/session_library.dart)
3. Makes [`SessionsPage`](lib/app/sessions_page.dart) hit `.when(loading: … CircularProgressIndicator)` for every reload (default `skipLoadingOnReload: false`)

Result: the whole Sessions list flashes/refreshes rapidly while a recording is active.

```mermaid
sequenceDiagram
  participant Decode as DecodePipeline
  participant Acq as AcquisitionSession
  participant List as sessionListProvider
  participant UI as SessionsPage
  Decode->>Acq: every EEG packet
  Acq->>Acq: _emit Streaming health
  Acq->>List: acquisitionStateProvider change
  List->>List: listSessions directory scan
  List->>UI: AsyncLoading then AsyncData
  UI->>UI: spinner / full ListView rebuild
```

The list only needs acquisition updates when `activeCsvSessionPath` changes (recording start/stop), not on health/rate ticks.

## Fix

### 1. Narrow the watch — [`lib/app/providers.dart`](lib/app/providers.dart)

In `SessionListNotifier.build()`, replace the full-state watch with a select on the active path only:

```dart
final activePath = ref.watch(
  acquisitionStateProvider.select(
    (async) => async.valueOrNull?.activeCsvSessionPath,
  ),
);
return SessionLibrary.listSessions(
  saveDirectory: settings.saveDirectory,
  activeSessionPath: activePath,
);
```

Riverpod `select` uses `==` on the selected `String?`, so health-only emissions no longer rebuild the list. Keep `ref.watch(settingsProvider)` so save-directory changes still refresh.

### 2. Keep prior data visible on reload — [`lib/app/sessions_page.dart`](lib/app/sessions_page.dart)

Use `skipLoadingOnReload: true` (and `skipLoadingOnRefresh: true` if available in this Riverpod version) on `sessionsAsync.when(...)` so pull-to-refresh / settings-driven rebuilds update in place instead of flashing the spinner over the whole list.

Add `key: ValueKey(s.path)` on each `ListTile` so Flutter can reuse tiles when the list does refresh.

## Out of scope

- Live-updating the active session’s `sizeLabel` during recording (sizes stay until manual refresh / tab re-entry / start-stop)
- Changing acquisition emit rate or health stream shape
