/// Temporary rollback switches for iOS connect reliability.
///
/// Recent extras (XDF, LSL outlet create, live sync, GPS, disconnect alerts)
/// are gated off so BLE arming can reach Streaming like the pre-feature build.
/// Flip individual flags back to `true` once connect is stable again.
class AcquisitionFeatureFlags {
  AcquisitionFeatureFlags._();

  static const bool xdf = true;
  static const bool lsl = true;
  static const bool liveSync = true;
  static const bool gps = true;
  static const bool backgroundDisconnectAlert = true;

  /// Master kill switch for live EEG/CQ SampleHub drainage and painting.
  ///
  /// When false, acquisition/sinks continue; the UI never drains `takeUiEeg`.
  /// Prefer [AppSettings.livePlotsEnabled] for a user-facing toggle; both must
  /// be true for plots to run (see `lib/plot/plot_isolation.dart`).
  static const bool livePlots = true;

  /// Master kill switch for offline Sessions EEG timeline review
  /// (pyPhoTimeline-style overview + stacked tracks).
  ///
  /// When false, hide/disable Sessions → “Review EEG…”. Live plots remain
  /// under [livePlots].
  static const bool offlineTimeline = true;
}
