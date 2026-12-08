---
name: Background disconnect alert
overview: Skip soft background-timeout UX. Add a local notification that fires only when the headset stays disconnected for more than 3 seconds while the app is backgrounded, so users can return and check reconnect status.
todos:
  - id: add-notifications-dep
    content: Add flutter_local_notifications; request notification permission on iOS+Android; minimal plugin init
    status: pending
  - id: disconnect-alert-coordinator
    content: Implement BackgroundDisconnectAlert (3s timer, lifecycle gate, one-shot per disconnect episode)
    status: pending
  - id: wire-providers
    content: Wire coordinator to acquisition stateStream + app lifecycle; clear on resume
    status: pending
  - id: unit-tests
    content: Unit-test arm/cancel/fire transitions without BLE
    status: pending
isProject: false
---

# Background disconnect notification (3s)

## Context

Indefinite iOS background EEG logging has no custom permission and no fixed OS expiry timer. [`bluetooth-central`](ios/Runner/Info.plist) already covers BLE wakeups while connected, so the prior soft-timeout warning is **out of scope**.

What matters instead: while backgrounded, the user cannot see [`AcquisitionReconnecting`](lib/domain/acquisition_state.dart). Link-loss already flows through [`_onLinkLost`](lib/acquisition/acquisition_session.dart) → `AcquisitionReconnecting` with backoff (~1s first delay). Foreground UI already shows that state.

## Behavior

```mermaid
sequenceDiagram
  participant BLE
  participant Session as AcquisitionSession
  participant Alert as BackgroundDisconnectAlert
  participant OS as LocalNotification

  BLE->>Session: disconnected
  Session->>Session: AcquisitionReconnecting
  Session->>Alert: state changed
  alt app foreground
    Alert->>Alert: ignore
  else app background
    Alert->>Alert: start 3s timer
    alt Streaming or Stop or Idle before 3s
      Alert->>Alert: cancel timer
    else still Reconnecting or Failed after 3s
      Alert->>OS: show notification
    end
  end
  Note over Alert: on resumed clear pending timer and cancel notification
```

- **Arm** when acquisition enters `AcquisitionReconnecting` (or `AcquisitionFailed` after give-up) **and** lifecycle is background (`paused` / `hidden` / `detached`; treat `inactive` as not-yet-background so quick system sheets do not spam).
- **Fire** only if still disconnected after **3 seconds** (still `Reconnecting` or `Failed`).
- **Cancel** if the app returns to foreground, user stops, or state returns to `Streaming` / `Idle` / `Stopping` before 3s.
- **One notification per disconnect episode**; re-arm only after a successful return to `Streaming` then another link-loss.
- **Foreground**: never show this notification (existing chips/UI are enough).
- **Tap** opens the app (default launch).

## Implementation

1. **Dependency + permissions**
   - Add `flutter_local_notifications` in [`pubspec.yaml`](pubspec.yaml).
   - Request notification permission on **iOS and Android** in [`lib/app/home_page.dart`](lib/app/home_page.dart) `_ensurePermissions` (today iOS skips `Permission.notification`).
   - Minimal iOS plist / AppDelegate init as required by the package (no new `UIBackgroundModes`).

2. **New coordinator** — e.g. [`lib/acquisition/background_disconnect_alert.dart`](lib/acquisition/background_disconnect_alert.dart)
   - Owns: lifecycle flag, 3s `Timer`, “already notified this episode” flag, notification show/cancel.
   - Pure logic testable without BLE (unit-test arm/cancel/fire transitions).
   - Platform-gated show via the notifications plugin; no-op on desktop if undesired, or allow all mobile.

3. **Wire-up**
   - Start the coordinator from app bootstrap ([`lib/main.dart`](lib/main.dart) / providers) with:
     - `acquisitionSessionProvider.state` + `stateStream`
     - `WidgetsBindingObserver` (or a thin lifecycle bridge) for background vs foreground
   - Keep [`AcquisitionSession`](lib/acquisition/acquisition_session.dart) free of notification UI; it already emits the right states.
   - On `AppLifecycleState.resumed`: cancel timer + dismiss the disconnect notification.

4. **Copy**
   - Title: `Headset disconnected`
   - Body: `No link for 3+ seconds — open the app to check reconnect.`

5. **Tests**
   - Unit tests for the coordinator: background + Reconnecting → fires at 3s; reconnect before 3s → no fire; foreground → no fire; resume cancels pending.

## Explicitly not in this change

- Soft background recording timeout / “1 minute before expiry” UX
- CoreBluetooth state restoration
- Changing reconnect backoff or FGS behavior on Android
