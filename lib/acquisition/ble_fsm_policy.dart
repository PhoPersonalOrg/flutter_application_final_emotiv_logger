import '../domain/acquisition_state.dart';

/// Pure guards for the BLE acquisition state machine.
///
/// Kept free of `flutter_blue_plus` so unit tests can cover transition policy
/// without mocking the radio.
abstract final class BleFsmPolicy {
  /// Scan may start from idle, failed, or an existing device-list scan state.
  static bool canStartScan(AcquisitionState state) =>
      state is AcquisitionIdle ||
      state is AcquisitionFailed ||
      state is AcquisitionScanning;

  /// User/auto connect must not interrupt an in-flight link lifecycle.
  static bool canConnect(AcquisitionState state) =>
      state is! AcquisitionConnecting &&
      state is! AcquisitionPreparing &&
      state is! AcquisitionStreaming &&
      state is! AcquisitionReconnecting &&
      state is! AcquisitionStopping;

  /// Rotate CSV/XDF into a new session folder without dropping BLE.
  static bool canSplit(AcquisitionState state) => state is AcquisitionStreaming;

  /// Link-lost recovery is only valid once Streaming (or an in-progress
  /// Reconnecting attempt) owns the session — never during prepare.
  static bool canHandleLinkLost(AcquisitionState state) =>
      state is AcquisitionStreaming || state is AcquisitionReconnecting;

  /// First caller wins; subsequent scanResults callbacks are ignored until
  /// [claimed] is cleared for a new auto-connect scan.
  static bool claimAutoConnect({
    required bool enabled,
    required bool alreadyClaimed,
  }) => enabled && !alreadyClaimed;
}

/// What to do when `81072f41` has produced no notifications since CCCD `01 00`.
enum StreamSilenceAction {
  /// Write CCCD off, wait, write it on again (one rising edge).
  retoggleCccd,

  /// Drop the link and reconnect once through the normal reconnect path.
  reconnectOnce,

  /// Stay connected and tell the user to power-cycle the headset.
  showPowerCycleHint,
}

/// First-connect silence recovery. Pure so tests can step it without a radio.
///
/// Each link may retoggle once. A user-level connect may reconnect once.
/// After that, the hint is terminal — the sequence must not loop.
abstract final class StreamSilencePolicy {
  static const waitForFirstNotify = Duration(milliseconds: 1500);
  static const cccdRetoggleGap = Duration(milliseconds: 300);
  static const cortexSettle = Duration(seconds: 1);
  static const mtuWait = Duration(seconds: 2);
  static const notifyDisableTimeout = Duration(milliseconds: 800);

  static const retoggleMessage = 'No EEG packets yet. Toggling notifications…';

  static const powerCycleHint =
      'Headset is connected but not sending EEG. Power the headset off and on.';

  /// [rawNotifies] counts `81072f41` payloads, not successful decodes.
  /// Returns null once any notification has arrived.
  static StreamSilenceAction? next({
    required int rawNotifies,
    required bool retoggleUsed,
    required bool reconnectUsed,
  }) {
    if (rawNotifies > 0) return null;
    if (!retoggleUsed) return StreamSilenceAction.retoggleCccd;
    if (!reconnectUsed) return StreamSilenceAction.reconnectOnce;
    return StreamSilenceAction.showPowerCycleHint;
  }
}
