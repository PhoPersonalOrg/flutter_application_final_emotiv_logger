---
name: Crash-safe recording files
overview: Make CSV/XDF recordings survive process crashes via existing incremental flushes, and on relaunch automatically salvage incomplete sessions (truncate bad tails, append missing XDF footers, mark session.json) so files are readable even if the last buffered samples are lost.
todos:
  - id: session-status
    content: Add recordingStatus/endedAt to session.json on start and clean stop
    status: pending
  - id: xdf-repair-api
    content: Add tolerant scan + truncate + append-missing-footers API in packages/xdf
    status: pending
  - id: session-recovery
    content: Implement SessionRecovery for CSV tails + XDF repair; run once at app startup
    status: pending
  - id: tests
    content: Unit tests for truncated XDF/CSV salvage and status transitions
    status: pending
isProject: false
---

# Crash-resilient CSV/XDF recordings

## Current behavior (gaps)

```mermaid
flowchart LR
  BLE[BLE packets] --> Hub[SampleHub]
  Hub --> Csv[CsvSink]
  Hub --> Xdf[XdfSink]
  Csv -->|"1s IOSink.flush + lifecycle flush"| DiskCsv[eeg/motion/cq/raw.csv]
  Xdf -->|"flushSync after each complete chunk"| DiskXdf[recording.xdf]
  Stop[Clean stop] --> Footers[XDF StreamFooters]
  Stop --> Close[close writers]
  Crash[Process crash] -.->|"no footers / possible truncated tail"| DiskXdf
  Crash -.->|"no endedAt / possible partial last CSV line"| DiskCsv
```

- **CSV** ([`lib/sinks/csv_sink.dart`](lib/sinks/csv_sink.dart)): already drains on hub events and `flush()`es every **1s** plus on app lifecycle ([`lib/app/home_page.dart`](lib/app/home_page.dart)). Line-oriented CSVs are usually usable after a crash; risks are an **unflushed ~1s Dart buffer** and a **partial last line** with no newline. `session.json` is written only at start — **never marked complete** on stop.
- **XDF** ([`packages/xdf/lib/src/xdf_writer.dart`](packages/xdf/lib/src/xdf_writer.dart)): each finished chunk is `flushSync`’d — good for mid-recording durability. **StreamFooters are only written in** [`XdfSink.stop`](lib/sinks/xdf_sink.dart). A crash can leave (a) missing footers (still often loadable by modern pyxdf) and/or (b) a **truncated final chunk** that breaks older readers. `XdfSink.flush()` only drains the hub; disk flush is already per-chunk.
- **No relaunch recovery** exists today ([`lib/main.dart`](lib/main.dart), [`lib/sessions/session_library.dart`](lib/sessions/session_library.dart)).

Goal: prefer **usable as-is**; if not, **repair on next launch** (last buffered samples may be lost).

**Scope note:** BLE link-loss already runs orderly `_csv.stop()` / `_xdf.stop()` (footers + close) then opens a **new** `session_*` folder on reconnect — those sessions are complete. Recovery targets **abrupt process death / force-quit** (and rare XDF open failures that close without footers), not reconnect.

## Approach

### 1. Mark session lifecycle in `session.json`

In [`CsvSink`](lib/sinks/csv_sink.dart) / session stop path used by [`AcquisitionSession._orderedTeardown`](lib/acquisition/acquisition_session.dart):

- On start: add `"recordingStatus": "recording"`.
- On clean `CsvSink.stop()`: rewrite/update `session.json` with `"recordingStatus": "complete"` and `"endedAt": <iso8601>`.
- Do not rewrite large CSV files; only update the small JSON meta.

This is the durable signal that a crash interrupted a session.

### 2. Keep incremental flush; keep live capture as uncompressed `.xdf`

- Keep CSV 1s + lifecycle flush. `IOSink.flush()` covers process kills; it is **not** `fsync` (hard power loss can still lose the last kernel-buffered write — accepted).
- Leave XDF per-chunk `flushSync` as-is; do **not** write mid-session footers (pyxdf does not require them; ClockOffset/Boundary already land every 5–10s).
- **Guard**: live session path stays `recording.xdf` only. `.xdfz` buffers the whole logical stream in memory until `close()` — a crash would lose the entire recording. Do not enable gzip for in-session writes.

### 3. Relaunch salvage: incomplete XDF + CSV tails

Add a small recovery module, e.g. [`lib/sessions/session_recovery.dart`](lib/sessions/session_recovery.dart), invoked once at app startup (from [`main.dart`](lib/main.dart) after `ensureInitialized`):

**Detect** under the configured save dir + app documents: `session_*` folders where `recordingStatus == "recording"` (or legacy: status missing **and** `recording.xdf` has headers/samples but **no** StreamFooter tags).

**Repair XDF** (new helpers in [`packages/xdf`](packages/xdf), exported for the app):

1. Soft-EOF scan (extend [`xdf_reader.dart`](packages/xdf/lib/src/xdf_reader.dart)): walk VarLenInt framing; on truncated/invalid final chunk **stop** instead of throw; return chunks + `lastGoodOffset`.
2. If file length &gt; last good offset → `truncate` to that offset (drops only the torn last chunk — same idea as pyxdf ≥ 1.18.0).
3. If any stream with a StreamHeader lacks a StreamFooter → append footers by walking complete Samples/ClockOffset chunks already on disk (derive `first_timestamp` / `last_timestamp` / `sample_count` / offset list per stream; reuse [`buildStreamFooterXml`](packages/xdf/lib/src/encoding.dart) via an append-only footer writer that does **not** rewrite magic/headers).
4. `flushSync` after repair.

**Repair CSV**: for each of `eeg.csv` / `motion.csv` / `cq.csv` / `raw.csv`, if the file does not end with `\n`, truncate to the last newline (drop partial line).

**Finalize meta**: set `recordingStatus: "recovered"`, `endedAt`, and a short `recoveryNote` (e.g. truncated XDF tail / CSV line). Skip the currently active session if acquisition is already running (startup normally runs before connect).

### 4. Wire-up

- Call `SessionRecovery.recoverAll(...)` once at startup (non-blocking `unawaited` with try/catch so a bad file never blocks UI).
- On clean stop, ensure status becomes `complete` even when XDF was disabled (CSV-only sessions).
- Sessions UI can optionally show recovered status later; not required for this change.

### 5. Tests

- **`packages/xdf`**: write a valid mid-recording file (headers + samples + offsets, no footers); append garbage / cut mid-chunk; soft-EOF + repair → `readXdfFile` succeeds, footers present, sample counts match complete chunks only.
- **App**: CSV file without trailing newline → recovery truncates; `session.json` `recording` → becomes `recovered`.
- Keep existing [`test/xdf_sink_test.dart`](test/xdf_sink_test.dart) clean-stop path unchanged.

## Explicitly out of scope

- Guaranteeing zero sample loss across hard power cuts (OS page cache / no portable fsync mandate).
- Mid-recording StreamFooters.
- Replaying lost hub queue samples after crash.
- Changing live Dropbox/SMB sync semantics (already appends growing files).
- Enabling `.xdfz` for live capture.
