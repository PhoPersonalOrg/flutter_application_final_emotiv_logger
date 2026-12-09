/// Temporary rollback switches for iOS connect reliability.
///
/// Recent extras (XDF, LSL outlet create, live sync, GPS, disconnect alerts)
/// are gated off so BLE arming can reach Streaming like the pre-feature build.
/// Flip individual flags back to `true` once connect is stable again.
class AcquisitionFeatureFlags {
  AcquisitionFeatureFlags._();

  static const bool xdf = false;
  static const bool lsl = false;
  static const bool liveSync = false;
  static const bool gps = false;
  static const bool backgroundDisconnectAlert = false;
}
