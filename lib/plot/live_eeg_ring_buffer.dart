import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/samples.dart';
import 'contact_quality_tier.dart';
import 'plot_downsample.dart';
import 'plot_prep_job.dart';

/// Lightweight immutable snapshot emitted at <=20 Hz for plot CustomPainters.
class LiveEegPlotSnapshot {
  const LiveEegPlotSnapshot({
    required this.revision,
    required this.channelCount,
    required this.sampleCount,
    required this.downsampledChannels,
    required this.latestOverallCq,
    required this.latestChannelGrades,
    required this.cqHistoryTiers,
    required this.cqHistoryChannelTiers,
    this.lagSamples = 0,
    this.historyLength = 0,
    this.viewWindowSamples = 0,
    this.lastWallClock,
    this.prepMicros = 0,
  });

  static final LiveEegPlotSnapshot empty = LiveEegPlotSnapshot(
    revision: 0,
    channelCount: EegSample.channelCount,
    sampleCount: 0,
    downsampledChannels: const [],
    latestOverallCq: 0,
    latestChannelGrades: Uint8List(EegSample.channelCount),
    cqHistoryTiers: Uint8List(0),
    cqHistoryChannelTiers: Uint8List(0),
    lagSamples: 0,
    historyLength: 0,
    viewWindowSamples: LiveEegRingBuffer.defaultViewWindowSamples,
    lastWallClock: null,
    prepMicros: 0,
  );

  /// Monotonically increasing revision so `shouldRepaint` is O(1) for data.
  final int revision;
  final int channelCount;

  /// Samples in the visible EEG window before LTTB (`0..viewWindowSamples`).
  final int sampleCount;

  /// Per-channel downsampled microvolt series (chronological, oldest -> newest),
  /// each normalized/drawn independently by `EegStackedLanePlot`.
  final List<Float64List> downsampledChannels;

  /// Latest overall Contact Quality percentage (`0..100`).
  final int latestOverallCq;

  /// Latest per-channel discrete Cortex CQ grades (`0, 1, 2, 4`) in `AF3..AF4` order.
  final Uint8List latestChannelGrades;

  /// Immutable committed summary CQ tier indices (`0..4`) for the visible CQ
  /// window, oldest -> newest.
  final Uint8List cqHistoryTiers;

  /// Immutable committed per-electrode CQ tier indices (`0..4`) for the visible
  /// CQ window, oldest -> newest, stored as `bin * channelCount + ch`.
  final Uint8List cqHistoryChannelTiers;

  /// How many samples behind the newest buffered sample the view end sits.
  final int lagSamples;

  /// Total EEG samples currently retained in the history ring.
  final int historyLength;

  /// Configured visible EEG window length in samples.
  final int viewWindowSamples;

  final DateTime? lastWallClock;

  /// Wall microseconds spent building this snapshot (LTTB / CQ mask).
  final int prepMicros;

  ContactQualityTier get latestTier =>
      ContactQualityTier.fromOverallPercent(latestOverallCq);

  bool get hasSamples => sampleCount > 0 && downsampledChannels.isNotEmpty;

  bool get isScrubbing => lagSamples > 0;
}

/// UI state for the live Signal preview: painted snapshot + follow/scrub flags.
class LiveEegPlotUiState {
  const LiveEegPlotUiState({
    required this.snapshot,
    required this.followingLive,
    required this.lagSamples,
    required this.historyLength,
    required this.viewWindowSamples,
    required this.maxLagSamples,
    this.plotsEnabled = true,
    this.lastPrepMicros = 0,
  });

  static final LiveEegPlotUiState empty = LiveEegPlotUiState(
    snapshot: LiveEegPlotSnapshot.empty,
    followingLive: true,
    lagSamples: 0,
    historyLength: 0,
    viewWindowSamples: LiveEegRingBuffer.defaultViewWindowSamples,
    maxLagSamples: 0,
  );

  final LiveEegPlotSnapshot snapshot;
  final bool followingLive;
  final int lagSamples;
  final int historyLength;
  final int viewWindowSamples;
  final int maxLagSamples;

  /// False when the acquisition-safe kill switch disables hub drainage.
  final bool plotsEnabled;

  /// Last PlotPrep wall time in microseconds (diagnostics / profile gates).
  final int lastPrepMicros;

  bool get canScrub => historyLength > viewWindowSamples || lagSamples > 0;
  bool get showLiveButton => !followingLive || lagSamples > 0;

  /// Seconds from the visible window start to newest sample (always ≥ 0).
  double get windowStartOffsetSeconds {
    final n = snapshot.sampleCount;
    if (n <= 0) {
      return lagSamples / EegSample.nominalRateHz;
    }
    return (lagSamples + n) / EegSample.nominalRateHz;
  }

  /// Compact label for [windowStartOffsetSeconds], e.g. `-38s`.
  String get windowStartOffsetLabel {
    final secs = windowStartOffsetSeconds.round();
    if (secs <= 0) return '0s';
    return '-${secs}s';
  }
}

/// Preallocated circular EEG history buffer + fixed-cadence CQ history.
///
/// Stores up to [windowSamples] (~60 s) of EEG and emits a shorter visible
/// viewport ([viewWindowSamples], ~3 s) via [snapshot], optionally lagged
/// behind live for scrubbing.
class LiveEegRingBuffer {
  LiveEegRingBuffer({
    this.channelCount = EegSample.channelCount,
    this.windowSamples = defaultHistorySamples,
    this.viewWindowSamples = defaultViewWindowSamples,
    this.targetDrawPoints = defaultTargetDrawPoints,
    this.cqBinDurationUs = defaultCqBinDurationUs,
    this.cqHistoryBins = defaultCqHistoryBins,
    this.cqViewBins = defaultCqViewBins,
  })  : assert(channelCount > 0),
        assert(windowSamples >= 4),
        assert(viewWindowSamples >= 4),
        assert(viewWindowSamples <= windowSamples),
        assert(targetDrawPoints >= 3),
        assert(cqBinDurationUs > 0),
        assert(cqHistoryBins > 0),
        assert(cqViewBins > 0),
        assert(cqViewBins <= cqHistoryBins),
        _data = Float64List(channelCount * windowSamples),
        _grades = Uint8List(channelCount * windowSamples),
        _latestChannelGrades = Uint8List(channelCount),
        _cqRing = Uint8List(cqHistoryBins),
        _cqChannelRing = Uint8List(cqHistoryBins * channelCount),
        _pendingChannelTiers = Uint8List(channelCount),
        _scratch = Float64List(viewWindowSamples),
        _scratchGrades = Uint8List(viewWindowSamples);

  /// ~60 s @ 128 Hz of scrubbable EEG history.
  static const int defaultHistorySamples = 7680;

  /// ~3 s @ 128 Hz visible rolling window.
  static const int defaultViewWindowSamples = 384;

  /// Backward-compatible alias for [defaultHistorySamples].
  static const int defaultWindowSamples = defaultHistorySamples;

  /// ~10 pts/s over a 3 s window, matching pyPhoTimeline live EEG cap.
  static const int defaultTargetDrawPoints = 48;

  /// 250 ms per committed CQ cell (~4 cells/s).
  static const int defaultCqBinDurationUs = 250000;

  /// 240 bins * 250 ms = 60 s of CQ history (matches EEG history depth).
  static const int defaultCqHistoryBins = 240;

  /// 60 bins * 250 ms = 15 s visible CQ strip.
  static const int defaultCqViewBins = 60;

  final int channelCount;

  /// History ring capacity in samples (oldest overwritten when full).
  final int windowSamples;

  /// Visible EEG window length in samples.
  final int viewWindowSamples;

  final int targetDrawPoints;
  final int cqBinDurationUs;

  /// CQ history ring capacity in bins.
  final int cqHistoryBins;

  /// Visible CQ strip length in bins.
  final int cqViewBins;

  /// Channel-major storage: channel `c`, slot `s` lives at `c * windowSamples + s`.
  final Float64List _data;

  /// Per-sample Cortex CQ grades, same channel-major layout as [_data].
  final Uint8List _grades;
  final Float64List _scratch;
  final Uint8List _scratchGrades;

  int _writeIndex = 0;
  int _length = 0;
  int _totalPushed = 0;
  int _latestOverallCq = 0;
  final Uint8List _latestChannelGrades;
  DateTime? _lastWallClock;
  int _revision = 0;

  // Fixed-grid CQ history state (prevents retroactive cell flicker).
  final Uint8List _cqRing;
  final Uint8List _cqChannelRing;
  final Uint8List _pendingChannelTiers;
  int _cqWrite = 0;
  int _cqLength = 0;
  int? _currentBinIndex;
  int _pendingBinTier = 0;

  int get length => _length;
  int get writeIndex => _writeIndex;

  /// Exclusive absolute sample index of the newest sample + 1.
  int get totalPushed => _totalPushed;

  /// Absolute index of the oldest retained sample.
  int get oldestAbsoluteIndex => _totalPushed - _length;

  int get latestOverallCq => _latestOverallCq;
  Uint8List get latestChannelGrades => Uint8List.fromList(_latestChannelGrades);
  DateTime? get lastWallClock => _lastWallClock;
  int get cqHistoryLength => _cqLength;

  /// Max lag (samples behind live) that still keeps a full view window in-ring.
  int get maxLagSamples {
    if (_length <= viewWindowSamples) return 0;
    return _length - viewWindowSamples;
  }

  void clear() {
    _data.fillRange(0, _data.length, 0.0);
    _grades.fillRange(0, _grades.length, 0);
    _latestChannelGrades.fillRange(0, _latestChannelGrades.length, 0);
    _cqRing.fillRange(0, _cqRing.length, 0);
    _cqChannelRing.fillRange(0, _cqChannelRing.length, 0);
    _pendingChannelTiers.fillRange(0, _pendingChannelTiers.length, 0);
    _writeIndex = 0;
    _length = 0;
    _totalPushed = 0;
    _latestOverallCq = 0;
    _lastWallClock = null;
    _cqWrite = 0;
    _cqLength = 0;
    _currentBinIndex = null;
    _pendingBinTier = 0;
    _revision++;
  }

  void pushAll(Iterable<EegSample> samples) {
    for (final s in samples) {
      push(s);
    }
  }

  void push(EegSample sample) {
    final values = sample.values;
    final n = values.length < channelCount ? values.length : channelCount;
    final slot = _writeIndex;
    final grades = sample.contactQualityGrades;
    for (var c = 0; c < n; c++) {
      final idx = c * windowSamples + slot;
      _data[idx] = values[c];
      _grades[idx] = c < grades.length ? grades[c].clamp(0, 4) : 0;
    }
    for (var c = n; c < channelCount; c++) {
      final idx = c * windowSamples + slot;
      _data[idx] = 0.0;
      _grades[idx] = 0;
    }

    _writeIndex = (slot + 1) % windowSamples;
    if (_length < windowSamples) {
      _length++;
    }
    _totalPushed++;

    var gradeSum = 0;
    for (var c = 0; c < channelCount; c++) {
      final g = c < grades.length ? grades[c].clamp(0, 4) : 0;
      _latestChannelGrades[c] = g;
      gradeSum += g;
    }
    final computedOverall =
        ((gradeSum * 100.0) / (channelCount * 4.0)).round().clamp(0, 100);
    _latestOverallCq =
        sample.overallCq > 0 ? sample.overallCq : computedOverall;
    _lastWallClock = sample.wallClock;
    _ingestCqSample(sample.receiveMonoUs, _latestOverallCq, _latestChannelGrades);
    _revision++;
  }

  void _ingestCqSample(
    int monoUs,
    int overallCq,
    Uint8List channelGrades,
  ) {
    final summaryTier = ContactQualityTier.fromOverallPercent(overallCq).index_;
    final binIdx = monoUs ~/ cqBinDurationUs;

    void updatePendingChannels() {
      for (var c = 0; c < channelCount; c++) {
        _pendingChannelTiers[c] =
            ContactQualityTier.fromCortexGrade(channelGrades[c]).index_;
      }
    }

    final cur = _currentBinIndex;
    if (cur == null) {
      _currentBinIndex = binIdx;
      _pendingBinTier = summaryTier;
      updatePendingChannels();
      return;
    }

    if (binIdx <= cur) {
      _pendingBinTier = summaryTier;
      updatePendingChannels();
      return;
    }

    // Commit the completed bin immutably.
    _commitCqBin(_pendingBinTier, _pendingChannelTiers);

    // Forward-fill any skipped bins (capped to ring size) with the last known tiers.
    final gap = binIdx - cur - 1;
    if (gap > 0) {
      final fillCount = gap > cqHistoryBins ? cqHistoryBins : gap;
      for (var i = 0; i < fillCount; i++) {
        _commitCqBin(_pendingBinTier, _pendingChannelTiers);
      }
    }

    _currentBinIndex = binIdx;
    _pendingBinTier = summaryTier;
    updatePendingChannels();
  }

  void _commitCqBin(int summaryTier, Uint8List channelTiers) {
    final dstSlot = _cqWrite;
    _cqRing[dstSlot] = summaryTier;
    final base = dstSlot * channelCount;
    for (var c = 0; c < channelCount; c++) {
      _cqChannelRing[base + c] = channelTiers[c];
    }
    _cqWrite = (dstSlot + 1) % cqHistoryBins;
    if (_cqLength < cqHistoryBins) {
      _cqLength++;
    }
  }

  /// Clamp [lagSamples] so the view window stays within retained history.
  int clampLagSamples(int lagSamples) {
    if (lagSamples <= 0 || _length == 0) return 0;
    return math.min(lagSamples, maxLagSamples);
  }

  /// Convert an EEG sample lag into CQ bin lag (nominal 128 Hz).
  int lagSamplesToCqBins(int lagSamples) {
    if (lagSamples <= 0) return 0;
    final seconds = lagSamples / EegSample.nominalRateHz;
    return (seconds * 1e6 / cqBinDurationUs).round().clamp(0, cqHistoryBins);
  }

  /// Copy channel [channel] in chronological order (oldest -> newest).
  Float64List readChannelChronological(int channel) {
    RangeError.checkValidIndex(channel, List.filled(channelCount, 0));
    final out = Float64List(_length);
    _copyChannelSliceInto(channel, out, 0, _length);
    return out;
  }

  void _copyChannelSliceInto(
    int channel,
    Float64List dest,
    int chronoStart,
    int count,
  ) {
    final base = channel * windowSamples;
    if (_length < windowSamples) {
      for (var i = 0; i < count; i++) {
        dest[i] = _data[base + chronoStart + i];
      }
      return;
    }
    for (var i = 0; i < count; i++) {
      final slot = (_writeIndex + chronoStart + i) % windowSamples;
      dest[i] = _data[base + slot];
    }
  }

  void _copyGradeSliceInto(
    int channel,
    Uint8List dest,
    int chronoStart,
    int count,
  ) {
    final base = channel * windowSamples;
    if (_length < windowSamples) {
      for (var i = 0; i < count; i++) {
        dest[i] = _grades[base + chronoStart + i];
      }
      return;
    }
    for (var i = 0; i < count; i++) {
      final slot = (_writeIndex + chronoStart + i) % windowSamples;
      dest[i] = _grades[base + slot];
    }
  }

  /// Visible window geometry for [lagSamples] (exclusive end index in chrono space).
  (int start, int count, int lag) _visibleWindow(int lagSamples, int vw) {
    final lag = clampLagSamples(lagSamples);
    if (_length == 0) return (0, 0, lag);
    final end = _length - lag;
    final count = end < vw ? end : vw;
    final start = end - count;
    return (start, count, lag);
  }

  /// Build a [PlotPrepJob] for [PlotPrepPipeline] without running LTTB here.
  PlotPrepJob buildPrepJob({
    int? maxPoints,
    int lagSamples = 0,
    int? viewWindowSamples,
    int? cqViewBins,
    bool maskPoorCq = true,
    bool gapAware = true,
  }) {
    final vw = viewWindowSamples ?? this.viewWindowSamples;
    final cqVw = cqViewBins ?? this.cqViewBins;
    final (start, count, lag) = _visibleWindow(lagSamples, vw);
    final (summaryHist, channelHist) = _buildCqHistorySnapshots(
      lagBins: lagSamplesToCqBins(lag),
      viewBins: cqVw,
    );
    final data = Float64List(channelCount * count);
    final grades = Uint8List(channelCount * count);
    for (var c = 0; c < channelCount; c++) {
      _copyChannelSliceInto(c, _scratch, start, count);
      _copyGradeSliceInto(c, _scratchGrades, start, count);
      final base = c * count;
      for (var i = 0; i < count; i++) {
        data[base + i] = _scratch[i];
        grades[base + i] = _scratchGrades[i];
      }
    }
    return PlotPrepJob(
      revision: _revision,
      channelCount: channelCount,
      sampleCount: count,
      channelMajorData: data,
      channelMajorGrades: grades,
      maxPoints: maxPoints ?? targetDrawPoints,
      maskPoorCq: maskPoorCq,
      gapAware: gapAware,
      latestOverallCq: _latestOverallCq,
      latestChannelGrades: Uint8List.fromList(_latestChannelGrades),
      cqHistoryTiers: summaryHist,
      cqHistoryChannelTiers: channelHist,
      lagSamples: lag,
      historyLength: _length,
      viewWindowSamples: vw,
      lastWallClockMs: _lastWallClock?.millisecondsSinceEpoch,
    );
  }

  /// Build an immutable snapshot for UI painting (sync; used by tests).
  ///
  /// Production live path prefers [buildPrepJob] + `PlotPrepPipeline`.
  /// [lagSamples] shifts the visible window end backward from the newest
  /// retained sample. EEG and CQ windows stay time-aligned.
  LiveEegPlotSnapshot snapshot({
    int? maxPoints,
    int lagSamples = 0,
    int? viewWindowSamples,
    int? cqViewBins,
    bool maskPoorCq = true,
    bool gapAware = true,
  }) {
    final vw = viewWindowSamples ?? this.viewWindowSamples;
    final cqVw = cqViewBins ?? this.cqViewBins;
    final (start, count, lag) = _visibleWindow(lagSamples, vw);
    final (summaryHist, channelHist) = _buildCqHistorySnapshots(
      lagBins: lagSamplesToCqBins(lag),
      viewBins: cqVw,
    );
    if (count == 0) {
      return LiveEegPlotSnapshot(
        revision: _revision,
        channelCount: channelCount,
        sampleCount: 0,
        downsampledChannels: const [],
        latestOverallCq: _latestOverallCq,
        latestChannelGrades: Uint8List.fromList(_latestChannelGrades),
        cqHistoryTiers: summaryHist,
        cqHistoryChannelTiers: channelHist,
        lagSamples: lag,
        historyLength: _length,
        viewWindowSamples: vw,
        lastWallClock: _lastWallClock,
      );
    }

    final cap = maxPoints ?? targetDrawPoints;
    final channels = List<Float64List>.generate(channelCount, (c) {
      _copyChannelSliceInto(c, _scratch, start, count);
      _copyGradeSliceInto(c, _scratchGrades, start, count);
      return prepareChannelSeries(
        series: _scratch,
        length: count,
        maxPoints: cap,
        grades: _scratchGrades,
        maskPoorCq: maskPoorCq,
        gapAware: gapAware,
      );
    }, growable: false);

    return LiveEegPlotSnapshot(
      revision: _revision,
      channelCount: channelCount,
      sampleCount: count,
      downsampledChannels: channels,
      latestOverallCq: _latestOverallCq,
      latestChannelGrades: Uint8List.fromList(_latestChannelGrades),
      cqHistoryTiers: summaryHist,
      cqHistoryChannelTiers: channelHist,
      lagSamples: lag,
      historyLength: _length,
      viewWindowSamples: vw,
      lastWallClock: _lastWallClock,
      prepMicros: 0,
    );
  }

  (Uint8List, Uint8List) _buildCqHistorySnapshots({
    int lagBins = 0,
    int? viewBins,
  }) {
    final includePending = _currentBinIndex != null ? 1 : 0;
    final committedCount = _cqLength;
    final total = committedCount + includePending;
    if (total == 0) return (Uint8List(0), Uint8List(0));

    final cappedCommitted =
        committedCount >= cqHistoryBins && includePending == 1
            ? cqHistoryBins - 1
            : committedCount;
    final fullLen = cappedCommitted + includePending;

    // Materialize full chronological CQ history (including pending).
    final fullSummary = Uint8List(fullLen);
    final fullChannels = Uint8List(fullLen * channelCount);
    final startLogical = committedCount - cappedCommitted;
    final ringOldest = _cqLength < cqHistoryBins ? 0 : _cqWrite;
    for (var i = 0; i < cappedCommitted; i++) {
      final idx = (ringOldest + startLogical + i) % cqHistoryBins;
      fullSummary[i] = _cqRing[idx];
      final srcBase = idx * channelCount;
      final dstBase = i * channelCount;
      for (var c = 0; c < channelCount; c++) {
        fullChannels[dstBase + c] = _cqChannelRing[srcBase + c];
      }
    }
    if (includePending == 1) {
      final lastIdx = fullLen - 1;
      fullSummary[lastIdx] = _pendingBinTier;
      final dstBase = lastIdx * channelCount;
      for (var c = 0; c < channelCount; c++) {
        fullChannels[dstBase + c] = _pendingChannelTiers[c];
      }
    }

    final vw = viewBins ?? cqViewBins;
    final maxLag = fullLen > vw ? fullLen - vw : 0;
    final lag = lagBins.clamp(0, maxLag);
    final end = fullLen - lag;
    final visible = end < vw ? end : vw;
    final start = end - visible;
    if (visible == fullLen && start == 0) {
      return (fullSummary, fullChannels);
    }

    final outSummary = Uint8List(visible);
    final outChannels = Uint8List(visible * channelCount);
    for (var i = 0; i < visible; i++) {
      outSummary[i] = fullSummary[start + i];
      final srcBase = (start + i) * channelCount;
      final dstBase = i * channelCount;
      for (var c = 0; c < channelCount; c++) {
        outChannels[dstBase + c] = fullChannels[srcBase + c];
      }
    }
    return (outSummary, outChannels);
  }

  /// Largest-Triangle-Three-Buckets (LTTB) downsampler for uniform-x series.
  static Float64List lttbDownsampleUniform(
    Float64List series,
    int length,
    int maxPoints,
  ) =>
      lttbDownsampleUniformFn(series, length, maxPoints);
}

/// Visible alias so existing call sites / tests keep importing the ring buffer.
Float64List lttbDownsampleUniformFn(
  Float64List series,
  int length,
  int maxPoints,
) =>
    lttbDownsampleUniform(series, length, maxPoints);
