---
name: Split recording button
overview: Add a Split control next to Stop on all platforms (iOS, Android, macOS, Windows) that finalizes the current session’s CSV files and recording.xdf, then immediately opens a new timestamped session while the headset, LSL, and network streams keep running.
todos:
  - id: split-api
    content: Add AcquisitionSession.splitRecording that closes CSV/XDF and opens a new session without disconnecting
    status: pending
  - id: split-button
    content: Add Split next to Stop on the shared Flutter home controls (all platforms), enabled only while streaming
    status: pending
  - id: split-test
    content: Test that a split yields two finalized-then-new session folders with CSV and XDF
    status: pending
isProject: false
---

# Split recording button

Match the other loggers ([`logger_app.py`](PhoLogToLabStreamingLayer/src/phologtolabstreaminglayer/logger_app.py) `split_recording`): close the current file, then start a new one without tearing down the source. Here a “file” is the session folder (`eeg.csv`, `motion.csv`, `cq.csv`, `raw.csv`, `session.json`, and `recording.xdf`).

## Behavior

- Show **Split** beside **Stop** in the shared Flutter UI [`lib/app/home_page.dart`](lib/app/home_page.dart) only while `AcquisitionStreaming` (files are open). This is the same control on iOS, Android, macOS, and Windows — not a macOS menu-bar-only action. Stop stays as it is and still disconnects. Session folders continue to use the existing per-platform save-directory policy (`CsvSink.startSession`).
- `AcquisitionSession.splitRecording()` in [`lib/acquisition/acquisition_session.dart`](lib/acquisition/acquisition_session.dart):
  - No-op unless streaming; ignore a second tap until the first split finishes.
  - Leave BLE, decode, `_acceptPackets`, LSL, and the network sink running. Do not set `_userStopRequested` or call `_orderedTeardown`.
  - `flush` + `stop` CSV and XDF so the old `session.json` is marked `complete` and `recording.xdf` gets stream footers (existing [`CsvSink.stop`](lib/sinks/csv_sink.dart) / [`XdfSink.stop`](lib/sinks/xdf_sink.dart)).
  - Open a new `session_<timestamp>` with the same identity, headset config, and settings already used in `_prepareAndStream`, then start XDF in that folder.
  - Re-emit `AcquisitionStreaming` with the new `sessionDir` and updated health so the path on the home screen changes.
  - Call `LiveSessionSync.start` for the new folder. That already detaches the previous Dropbox/SMB/SFTP run and commits it in the background, so Split does not wait on the 60s stop timeout.
- Samples that arrive during the brief close/reopen stay in the hub queues (2048 deep) and are written into the new files on the next drain. LSL and network queues are untouched.

```mermaid
sequenceDiagram
  participant UI
  participant Session as AcquisitionSession
  participant Files as CsvSink_XdfSink
  participant Sync as LiveSessionSync
  UI->>Session: Split
  Session->>Files: flush and stop current session
  Session->>Files: startSession new timestamp folder
  Session->>Sync: start new path
  Note over Sync: previous session commits in background
  Session->>UI: still Streaming, new sessionDir
```

## Test

Extend [`test/xdf_sink_test.dart`](test/xdf_sink_test.dart) (or a small new test) to write a sample, stop, start a second session, write another sample, and assert two session folders each contain CSV rows and a readable `recording.xdf`, with the first `session.json` marked `complete`.
