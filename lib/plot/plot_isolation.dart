/// Acquisition-safe live-plot invariants.
///
/// Full-rate capture and storage are the product. Charts are observational
/// niceties and must never starve BLE, decode, CSV, XDF, or LSL.
///
/// Hard rules (do not regress):
/// 1. Sample-rate UI data flows only through [SampleHub] `uiAvailable` /
///    `takeUiEeg` with **drop-oldest** capacity — never first-class queues.
/// 2. Exactly **one** packet-rate hub consumer: `liveEegPlotProvider`. Status
///    surfaces, widgets, and offline review must not subscribe to the hub.
/// 3. Viewport emissions stay coalesced at **≤20 Hz** (`50 ms`). Never raise
///    plot rate to chase visual fidelity during Streaming.
/// 4. No awaits, disk I/O, STFT, or heavy prep on BLE notify, decode publish,
///    or sink drain paths. LTTB / gap-aware downsample run on [PlotPrepPipeline].
/// 5. If a visual feature cannot stay cheap under streaming, cut it or confine
///    it to offline / non-recording review ([OfflineEegTimelinePage]).
/// 6. Kill switches:
///    - Live hub drain/paint: [AcquisitionFeatureFlags.livePlots] and
///      [AppSettings.livePlotsEnabled] — both must be true to drain the hub.
///    - Offline Sessions timeline: [AcquisitionFeatureFlags.offlineTimeline]
///      — when false, Sessions → “Review EEG…” is disabled.
///
/// Validation gates before any GPU / OpenGL experiment:
/// - Streaming stress: CSV/XDF/LSL drop counters must not rise vs baseline.
/// - UI drops may rise; acquisition queues must not.
/// - [PlotPaintBudget.lastPaintMicros] should stay well under one frame
///   (~8–12 ms budget for the EEG CustomPainter alone).
library;

import '../acquisition/acquisition_feature_flags.dart';
import '../app/settings.dart';

/// True when live EEG/CQ plots may drain the SampleHub UI queue.
bool livePlotsEnabled({required AppSettings settings}) {
  return AcquisitionFeatureFlags.livePlots && settings.livePlotsEnabled;
}

/// Lightweight paint-budget sampler for CustomPainters and tests.
///
/// Records wall-clock micros spent in the last `paint` call. Not on the
/// acquisition hot path — painters only update these counters after drawing.
class PlotPaintBudget {
  PlotPaintBudget._();

  /// Soft warn threshold for a single EEG/CQ paint (~half of 16.7 ms @ 60 Hz).
  static const int warnThresholdMicros = 8000;

  /// Hard fail threshold used by automated paint-budget tests.
  static const int testFailThresholdMicros = 50000;

  static int lastPaintMicros = 0;
  static int paintCount = 0;
  static int maxPaintMicros = 0;
  static String? lastPainterName;

  /// Last PlotPrep isolate/sync LTTB wall time (microseconds).
  static int lastPrepMicros = 0;
  static int maxPrepMicros = 0;

  static void record(String painterName, int micros) {
    lastPainterName = painterName;
    lastPaintMicros = micros;
    paintCount++;
    if (micros > maxPaintMicros) maxPaintMicros = micros;
  }

  static void recordPrep(int micros) {
    lastPrepMicros = micros;
    if (micros > maxPrepMicros) maxPrepMicros = micros;
  }

  static void reset() {
    lastPaintMicros = 0;
    paintCount = 0;
    maxPaintMicros = 0;
    lastPainterName = null;
    lastPrepMicros = 0;
    maxPrepMicros = 0;
  }

  static bool get isWithinWarnBudget =>
      lastPaintMicros <= warnThresholdMicros;
}
