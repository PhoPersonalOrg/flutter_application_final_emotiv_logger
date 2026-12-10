---
name: XDF stream sync metadata
overview: Make Flutter XDF StreamHeaders feature-complete and identical to emotiv-lsl LSL outlet StreamInfo.desc (channels, device fields, manufacturer/version, and full EasyTimeSync/phopylslhelper sync metadata) so PhoOfflineEEG and other downstream XDF readers load them the same as LabRecorder captures.
todos:
  - id: shared-outlet-meta
    content: Add shared emotiv-lsl outlet StreamInfo/desc XML builder (readable_dt_str, phopylslhelper EasyTimeSync, common+per-stream desc, source_id scheme)
    status: completed
  - id: wire-xdf-sink
    content: Rewrite XdfSink headers to use the shared builder; pass identity/config/headband; fix Motion type to SIGNAL and source_id to Emotiv Epoc X_8_<keyhex>
    status: completed
  - id: wire-lsl-sink
    content: Point LslSink channel/common desc at the same builder so live LSL outlets match emotiv-lsl when the LSL flag is re-enabled
    status: completed
  - id: wire-session-args
    content: Pass DeviceIdentity, HeadsetConfig, and headbandPosition into XdfSink.startSession (and LslSink.start) from acquisition_session prepare/split
    status: completed
  - id: tests-parity
    content: Extend xdf_sink_test (and focused unit tests) to assert full desc/phopylslhelper/channel parity for EEG, eQuality, and Motion
    status: completed
isProject: false
---

# Full emotiv-lsl StreamHeader parity for Flutter XDF

## Goal

XDF StreamHeaders written by this app must be **feature-complete and identical** to the LSL outlets produced by [`emotiv_epoc_x.py`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/emotiv-lsl/emotiv_lsl/emotiv_epoc_x.py) + [`emotiv_base.add_lsl_outlet_info_common`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/emotiv-lsl/emotiv_lsl/emotiv_base.py) + [`EasyTimeSyncParsingMixin_add_lsl_outlet_info`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/phopylslhelper/src/phopylslhelper/easy_time_sync.py). LabRecorder only records outlet `desc`; Flutter writes XDF directly, so it must embed the same XML.

## Cause (current gap)

[`XdfSink._streamHeaderXml`](lib/sinks/xdf_sink.dart) only emits `<desc><channels>…</desc>` (label/unit/type, no scaling, no device/common/phopylslhelper). PhoOfflineEEG then fails:

> we need the stream start custom metadata unless in `(should_load_full_file_data==False)` mode.

Known Flutter vs emotiv-lsl inventory divergences ([`test_client_compat_inventory.py`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/emotiv-lsl/tests/test_client_compat_inventory.py)) that this plan also closes in XDF (and LSL sink):

- Motion type: Flutter `Accelerometer` → emotiv-lsl `SIGNAL`
- `source_id`: Flutter BLE `remoteId` → `Emotiv Epoc X_8_<crypto_key_hex>`

## Reference outlet inventory (ground truth)

### Top-level StreamInfo (all three)

| Field | EEG | eQuality | Motion |
|------|-----|----------|--------|
| name | `Epoc X` | `Epoc X eQuality` | `Epoc X Motion` |
| type | `EEG` | `Raw` | `SIGNAL` |
| channel_count | 14 | 14 | 10 |
| channel_format | float32 | float32 | float32 |
| source_id | `Emotiv Epoc X_8_<keyhex>` (shared) | same | same |

### Common `desc` ([`add_lsl_outlet_info_common`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/emotiv-lsl/emotiv_lsl/emotiv_base.py))

```xml
<manufacturer>emotiv_lsl</manufacturer>
<version>0.1.4</version>
<description>Logged by the open-source tool 'emotiv_lsl' to record raw data from Emotiv headsets.</description>
```

### EasyTimeSync / `phopylslhelper` (required by PhoOfflineEEG)

At outlet construction, emotiv-lsl only captures **`stream_start`** (`init_EasyTimeSyncParsingMixin` → `capture_stream_start_timestamps`). It does **not** call `capture_recording_start_timestamps`, so outlets do **not** include `recording_start_*`. Match that exactly:

```xml
<phopylslhelper>
  <version>1.0.3</version>
  <stream_start_datetime>2026-12-09 07:54:37 PM</stream_start_datetime>
  <stream_start_lsl_local_offset_seconds>1733783677.123456</stream_start_lsl_local_offset_seconds>
</phopylslhelper>
```

- Datetime via [`readable_dt_str`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/phopylslhelper/src/phopylslhelper/general_helpers.py): UTC `%Y-%m-%d %I:%M:%S %p`
- Offset: same capture domain as sample timestamps. Flutter samples use `receiveMonoUs/1e6` where `receiveMonoUs = DateTime.now().microsecondsSinceEpoch` → set offset to that same epoch-seconds value at header write
- Capture **once** per `startSession` and reuse for all three streams
- Parser ([`parse_and_add_lsl_outlet_info_from_desc`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/phopylslhelper/src/phopylslhelper/easy_time_sync.py)) flattens every `*_datetime` / `*_lsl_local_offset_seconds` under `phopylslhelper`; PhoOfflineEEG requires `stream_start_datetime` present as a column

### Device `desc` ([`_append_usb_device_desc`](file:///Users/pho/repo/EmotivEpocRepos2025/ACTIVE_DEV/emotiv-lsl/emotiv_lsl/emotiv_epoc_x.py))

Emit when values are available from Flutter identity/config:

- `usb_dongle_serial` ← `identity.btKeyHex` (BLE analogue of str `serial_number`)
- `headset_serial` ← `EPOCX-{btKeyHex}` (or `disSerialHex` if already `EPOCX-…`)
- `headset_fw` ← `0xHHHH` from `HeadsetConfig.headsetFirmwareHex`
- `dongle_fw` ← only if `dongleFirmware != 0`
- `crypto_version` ← `V4` / `V2` from `sessionKey.isV4`

### Per-stream `desc` + channels

**EEG** (`get_lsl_outlet_eeg_stream_info`):

- channels: each `label`, `unit=microvolts`, `type=EEG`, `scaling_factor=1`
- `cap`: `name=easycap-M1`, `labelscheme=10-20`
- `adc_div`: `7.8` if `eegResolutionBits >= 16` else `1.95`
- `adc_scale_note`: Mode-7 16-bit default text (exact string from emotiv-lsl)
- `eeg_layout`: exact emotiv-lsl Mode-7 layout string
- then device desc + common + phopylslhelper

**eQuality** (`get_lsl_outlet_electrode_quality_stream_info`):

- channels: `qAF3..qAF4`, `unit=cq`, `type=CQ`, `scaling_factor=1`
- `cap`: same easycap-M1 / 10-20
- `cq_note`: exact Mode-7 demux note string from emotiv-lsl
- then device desc + common + phopylslhelper

**Motion** (`get_lsl_outlet_motion_stream_info`):

- type **`SIGNAL`** (not Accelerometer)
- channels with per-group metadata:
  - Q0–Q3: `unit=normalized`, `type=QUAT`, `scaling_factor=16384`
  - AccX–Z: `unit=g`, `type=ACC`, `scaling_factor=8191`
  - MagX–Z: `unit=uT`, `type=MAG`, `scaling_factor=6`
- `motion_layout`: `Epoc X USB 32B encrypted type 0x20 (20B BE int16 + 12B pad): Q/ACC/MAG ({headband})`
- `headband_position`: `top` / `back` from settings
- then device desc + common + phopylslhelper

```mermaid
flowchart TB
  sync["Capture stream_start once"] --> builder["EmotivLslOutletMeta builder"]
  identity["DeviceIdentity + HeadsetConfig + headband"] --> builder
  builder --> eegXml["EEG StreamHeader XML"]
  builder --> cqXml["eQuality StreamHeader XML"]
  builder --> motionXml["Motion StreamHeader XML"]
  eegXml --> xdf["recording.xdf"]
  cqXml --> xdf
  motionXml --> xdf
  builder --> lsl["LslSink outlet desc when LSL enabled"]
```

## Implementation

### 1. Shared builder module

Add something like [`lib/sinks/emotiv_lsl_outlet_meta.dart`](lib/sinks/emotiv_lsl_outlet_meta.dart) (name flexible) that owns:

- Constants: manufacturer `emotiv_lsl`, app version `0.1.4`, phopylslhelper version `1.0.3`, device_name `Emotiv Epoc X`, KeyModel `8`, exact note/layout strings copied from emotiv-lsl
- `readableDtStr(DateTime utc)` matching Python
- `lslSourceId(Uint8List keyBytes)` → `Emotiv Epoc X_8_<lowercase_hex>`
- `StreamStartSync` capture helper (`datetime` + `offsetSeconds`)
- `buildEegInfoXml(...)`, `buildQualityInfoXml(...)`, `buildMotionInfoXml(...)` returning full `<?xml…><info>…</info>` strings (or desc-only + callers fill top-level — prefer **full info XML** so XDF and tests share one shape)
- Inputs: sourceId, hostname, rates, channel labels already in [`samples.dart`](lib/domain/samples.dart), sync point, headband, adc_div / firmware / serials / crypto_version

Keep XML escaping safe for text fields (serials/notes are ASCII today).

### 2. Wire [`XdfSink`](lib/sinks/xdf_sink.dart)

- Expand `startSession` args: identity/key bytes (or precomputed sourceId), `HeadsetConfig` (or adc/fw/serial fields), `HeadbandPosition`
- Replace `_streamHeaderXml` with shared builders
- Motion stream type → `SIGNAL`
- Use emotiv-lsl `source_id` scheme (stop using BLE remoteId for XDF headers)
- Capture one sync point before writing the three headers

### 3. Wire [`LslSink`](lib/sinks/lsl_sink.dart)

Same metadata via liblsl `description` XML tree (or generate XML and apply child values equivalently) so live outlets match when LSL is re-enabled. Use same source_id / Motion `SIGNAL` / phopylslhelper / device fields. Keep behind existing feature flag; still implement now so both sinks stay aligned.

### 4. Wire [`acquisition_session.dart`](lib/acquisition/acquisition_session.dart)

Both prepare and split XDF (and LSL) start calls pass `_identity`, `_headsetConfig`, `_settings.headbandPosition` instead of only `device.remoteId.str`.

### 5. Tests

[`test/xdf_sink_test.dart`](test/xdf_sink_test.dart) (+ small unit test for the builder if helpful):

For each of the three StreamHeaders, assert presence/values of:

- name/type/source_id pattern `Emotiv Epoc X_8_`
- manufacturer / version / description
- `phopylslhelper` version + `stream_start_datetime` + `stream_start_lsl_local_offset_seconds` (datetime regex `^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} (AM|PM)$`)
- EEG: `scaling_factor`, `cap`, `adc_div`, `adc_scale_note`, `eeg_layout`, device fields
- CQ: `cq_note`, `cap`, CQ channel labels
- Motion: type `SIGNAL`, QUAT/ACC/MAG units+scaling, `motion_layout`, `headband_position`

## Out of scope

- `recording_start_*` keys (not present on emotiv-lsl outlet creation)
- Changing PhoOfflineEEG itself
- Re-enabling the LSL feature flag (builder wired; flag stays as-is)

## Verify

1. `flutter test test/xdf_sink_test.dart` (and any new builder test)
2. Short live XDF recording → headers contain full emotiv-lsl desc
3. PhoOfflineEEG import of that `recording.xdf` proceeds past stream-start metadata requirement
