---
name: XDF stream sync metadata
overview: Embed LabRecorder/emotiv-lsl-compatible `phopylslhelper` stream-start sync metadata into each XDF StreamHeader so PhoOfflineEEG can load `recording.xdf` in full-data mode.
todos:
  - id: embed-phopylslhelper
    content: Capture sync point in XdfSink.startSession and embed phopylslhelper stream_start_* + version in each StreamHeader desc
    status: pending
  - id: test-header-metadata
    content: Extend xdf_sink_test.dart to assert phopylslhelper keys are present in all three stream headers
    status: pending
isProject: false
---

# Add phopylslhelper stream-start metadata to XDF headers

## Cause

PhoOfflineEEG ([`xdf_files.py`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/PhoPyMNEHelper/src/phopymnehelper/xdf_files.py) ~1016–1023) requires per-stream `stream_start_datetime` after parsing StreamHeader `desc`. Without it (and `should_load_full_file_data=True`), it raises exactly the error you saw.

**LabRecorder does not invent this metadata.** It records whatever is already in each LSL outlet’s `StreamInfo.desc`. On the Python path, [`EasyTimeSyncParsingMixin_add_lsl_outlet_info`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/phopylslhelper/src/phopylslhelper/easy_time_sync.py) (called from [`emotiv_base.add_lsl_outlet_info_common`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/emotiv-lsl/emotiv_lsl/emotiv_base.py)) writes:

```xml
<desc>
  <channels>...</channels>
  <!-- other emotiv fields -->
  <phopylslhelper>
    <version>1.0.3</version>
    <stream_start_datetime>2026-12-09 07:54:37 PM</stream_start_datetime>
    <stream_start_lsl_local_offset_seconds>12345.678901</stream_start_lsl_local_offset_seconds>
  </phopylslhelper>
</desc>
```

Datetime format is [`readable_dt_str`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/phopylslhelper/src/phopylslhelper/general_helpers.py): `%Y-%m-%d %I:%M:%S %p` in UTC (e.g. `2026-12-09 07:54:37 PM`).

The Flutter writer builds headers in [`XdfSink._streamHeaderXml`](lib/sinks/xdf_sink.dart) with only channels:

```430:431:lib/sinks/xdf_sink.dart
        '<desc><channels>${channels.toString()}</channels></desc>'
        '</info>';
```

So pyxdf never yields `stream_start_datetime`, and PhoOfflineEEG skips the file.

```mermaid
flowchart LR
  subgraph labPath [LabRecorder path]
    EmotivLsl["emotiv-lsl outlets"] -->|"desc/phopylslhelper"| LabRec[LabRecorder]
    LabRec --> XdfGood["recording.xdf with sync"]
  end
  subgraph flutterPath [Flutter path today]
    XdfSink["XdfSink._streamHeaderXml"] -->|"desc/channels only"| XdfBad["recording.xdf"]
  end
  XdfGood --> PhoOK[PhoOfflineEEG loads]
  XdfBad --> PhoFail["missing stream start custom metadata"]
```

## Clock domain (important)

XDF sample timestamps are `receiveMonoUs / 1e6`, and `receiveMonoUs` is set from `DateTime.now().microsecondsSinceEpoch` in [`acquisition_session._enqueueRaw`](lib/acquisition/acquisition_session.dart) — i.e. **Unix epoch seconds**, not a true LSL `local_clock()`.

PhoOfflineEEG converts with:
`unix = stream_start_datetime + (ts - stream_start_lsl_local_offset_seconds)`.

So at header-write time, capture one sync point used by all three streams:

- `stream_start_datetime` = UTC wall clock, formatted with `readable_dt_str`
- `stream_start_lsl_local_offset_seconds` = that same moment as `microsecondsSinceEpoch / 1e6` (same domain as sample timestamps)

That makes the conversion identity to within the whole-second truncation of `readable_dt_str` (same precision as LabRecorder/emotiv-lsl).

## Implementation

**File:** [`lib/sinks/xdf_sink.dart`](lib/sinks/xdf_sink.dart)

1. Add a small `readableDtStr(DateTime utc)` helper matching Python `%Y-%m-%d %I:%M:%S %p` (zero-padded 01–12 hour, `AM`/`PM`, UTC).
2. In `startSession`, before writing headers, capture once:
   - `final syncWall = DateTime.now().toUtc();`
   - `final syncOffsetSec = syncWall.microsecondsSinceEpoch / 1e6;`
3. Extend `_streamHeaderXml` to accept those values and emit under `<desc>`:

```xml
<desc>
  <channels>...</channels>
  <phopylslhelper>
    <version>1.0.3</version>
    <stream_start_datetime>...</stream_start_datetime>
    <stream_start_lsl_local_offset_seconds>...</stream_start_lsl_local_offset_seconds>
  </phopylslhelper>
</desc>
```

Pass the same sync pair into EEG, eQuality, and Motion headers (mirrors near-simultaneous outlet creation).

**Tests:** [`test/xdf_sink_test.dart`](test/xdf_sink_test.dart)

After writing/closing `recording.xdf`, assert each StreamHeader XML contains:

- `<phopylslhelper>`
- `<stream_start_datetime>`
- `<stream_start_lsl_local_offset_seconds>`
- `<version>1.0.3</version>`

Optionally assert datetime string matches the `YYYY-MM-DD HH:MM:SS AM|PM` pattern.

## Out of scope

- LSL outlet `desc` in [`lsl_sink.dart`](lib/sinks/lsl_sink.dart) (feature-flagged off; not what PhoOfflineEEG is reading here).
- Extra emotiv_lsl fields (`manufacturer`, channel `scaling_factor`, etc.) — not required for this parse failure.

## Verify

1. Run `flutter test test/xdf_sink_test.dart`.
2. Record a short session with XDF enabled; confirm StreamHeaders contain `phopylslhelper` (e.g. via existing package reader or strings).
3. Re-run the same PhoOfflineEEG session import; full-data load should proceed past the previous error.