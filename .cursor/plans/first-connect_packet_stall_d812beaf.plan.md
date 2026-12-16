---
name: First-connect packet stall
overview: The first BLE connection marks Streaming as soon as the EEG notify subscribe is acknowledged, often before the headset has finished MTU negotiation and its post-read settle. Notifications never start until a power cycle forces a clean reconnect. Wait for a usable MTU, match Cortex’s quiet gap before enabling notifications, and recover automatically if the radio stays silent.
todos:
  - id: wait-mtu
    content: Wait for ATT MTU >= 87 before EEG CCCD and record the settled MTU
    status: completed
  - id: cortex-gap
    content: Add the 1000 ms post-read quiet gap, enable EEG/motion CCCD before battery, and accept packets before setNotify
    status: completed
  - id: silence-recovery
    content: On 1.5 s of silence, retoggle CCCD once, then one reconnect, then a power-cycle hint
    status: completed
  - id: cccd-off
    content: Write CCCD off before disconnect, with a short timeout
    status: completed
  - id: policy-test
    content: Unit-test the silence recovery steps
    status: completed
isProject: false
---

# First-connect Streaming with zero packets

Streaming is not “packets are flowing.” In [`lib/acquisition/acquisition_session.dart`](lib/acquisition/acquisition_session.dart), `_prepareAndStreamBody` calls `_armNotifications` (GATT reads, then `setNotifyValue(true)` on `81072f41`) and then emits `AcquisitionStreaming` at the `_acceptPackets = true` line. `EEG pkts` only increments on a successful decode, so a live link with no notifications stays at 0 forever.

EPOC X does not use a start-stream write. Cortex starts data by writing CCCD `01 00` on `81072f41`, and only after the link is actually ready:

- The headset itself raises ATT MTU to 87 (required for 64/84-byte notifications). On Apple this is asynchronous and there is no `requestMtu`. [`_negotiateLinkParameters`](lib/acquisition/acquisition_session.dart) only samples `mtuNow` once, before discovery, and only waits on Android.
- The Qt stack then waits **1000 ms** after the serial / firmware / `81072f44` reads before any CCCD write (`03_BLE_GATT_Protocol.md` §6.2). This app writes CCCD immediately, then does more GATT (legacy motion notify, battery read/notify).

A power-cycle drops the link. [`_onLinkLost`](lib/acquisition/acquisition_session.dart) reconnects only after the headset is advertising again, so that second prepare runs against a booted radio and data appears at once. The first connect never gets that settle.

```mermaid
sequenceDiagram
  participant App
  participant Headset
  App->>Headset: connect
  Note over Headset: MTU exchange still in flight
  App->>Headset: read serial, firmware, 81072f44
  App->>Headset: CCCD 01 00 immediately
  Headset-->>App: write ACK, no notifications
  App->>App: state Streaming, EEG pkts 0
  Note over Headset: power cycle
  App->>Headset: reconnect after advertise
  Headset-->>App: notifications at 128 Hz
```

## Changes

All in [`lib/acquisition/acquisition_session.dart`](lib/acquisition/acquisition_session.dart), with a small pure helper next to [`lib/acquisition/ble_fsm_policy.dart`](lib/acquisition/ble_fsm_policy.dart) so the recovery steps are unit-tested without a radio.

1. **Wait for MTU >= 87 before CCCD.** After connect, listen to `device.mtu` until `mtuNow >= EmotivBleUuids.minAttMtu` (87) or ~2s. Keep the Android `requestMtu(247)` / high connection priority. Store the settled value in `negotiatedMtu` even when it is still 23, so the Health card shows the real MTU on a bad first connect.

2. **Cortex quiet gap, then subscribe.** After the DIS and `81072f44` reads, wait 1000 ms with no other GATT, then `setNotifyValue(true)` on `81072f41` and legacy `81072f42`. Subscribe battery only after those two. Set `_acceptPackets = true` immediately before the EEG `setNotifyValue`, so the first frames are counted and written instead of dropped during CSV/XDF open.

3. **Silence recovery, once.** Count raw `81072f41` notifications (not decode successes). If none arrive within ~1.5 s of the CCCD ack:
   - Toggle notify off, wait ~300 ms, notify on (one rising edge).
   - If still silent, one automatic disconnect/reconnect through the existing reconnect path.
   - If that attempt is also silent, stay connected and set `decodeMessage` to a power-cycle hint (already shown on the Health card). Do not loop.

4. **Clean CCCD on disconnect.** Before `_forceDisconnect`, `setNotifyValue(false)` on the stream characteristics (Cortex NRF writes `00 00` before disconnect) so the next first connect is not talking to a headset that still owns a dead session. Bound the writes so teardown cannot hang.

## Tests

Add a unit test for the silence policy: no notifies yet → retoggle; still none → one reconnect; still none → surface the hint and stop. No radio or device run in this change.
