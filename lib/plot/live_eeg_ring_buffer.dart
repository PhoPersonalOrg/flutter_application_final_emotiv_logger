import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/samples.dart';
import 'contact_quality_tier.dart';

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
        _latestChannelGrades = Uint8List(channelCount),
        _cqRing = Uint8List(cqHistoryBins),
        _cqChannelRing = Uint8List(cqHistoryBins * channelCount),
        _pendingChannelTiers = Uint8List(channelCount),
        _scratch = Float64List(viewWindowSamples);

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
  final Float64List _scratch;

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
    for (var c = 0; c < n; c++) {
      _data[c * windowSamples + slot] = values[c];
    }
    for (var c = n; c < channelCount; c++) {
      _data[c * windowSamples + slot] = 0.0;
    }

    _writeIndex = (slot + 1) % windowSamples;
    if (_length < windowSamples) {
      _length++;
    }
    _totalPushed++;

    final grades = sample.contactQualityGrades;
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

  /// Build an immutable snapshot for UI painting.
  ///
  /// [lagSamples] shifts the visible window end backward from the newest
  /// retained sample. EEG and CQ windows stay time-aligned.
  LiveEegPlotSnapshot snapshot({
    int? maxPoints,
    int lagSamples = 0,
    int? viewWindowSamples,
    int? cqViewBins,
  }) {
    final lag = clampLagSamples(lagSamples);
    final vw = viewWindowSamples ?? this.viewWindowSamples;
    final cqVw = cqViewBins ?? this.cqViewBins;
    final (summaryHist, channelHist) = _buildCqHistorySnapshots(
      lagBins: lagSamplesToCqBins(lag),
      viewBins: cqVw,
    );

    if (_length == 0) {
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
        historyLength: 0,
        viewWindowSamples: vw,
        lastWallClock: _lastWallClock,
      );
    }

    final end = _length - lag;
    final count = end < vw ? end : vw;
    final start = end - count;

    final cap = maxPoints ?? targetDrawPoints;
    final channels = List<Float64List>.generate(channelCount, (c) {
      _copyChannelSliceInto(c, _scratch, start, count);
      return lttbDownsampleUniform(_scratch, count, cap);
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
  ) {
    if (length <= 0) return Float64List(0);
    final effectiveMax = maxPoints < 3 ? (length < 3 ? length : 3) : maxPoints;
    if (length <= effectiveMax) {
      final copy = Float64List(length);
      for (var i = 0; i < length; i++) {
        copy[i] = series[i];
      }
      return copy;
    }

    final out = Float64List(effectiveMax);
    out[0] = series[0];
    out[effectiveMax - 1] = series[length - 1];

    final bucketSize = (length - 2) / (effectiveMax - 2);
    var prevIdx = 0;

    for (var i = 1; i < effectiveMax - 1; i++) {
      final rangeStart = ((i - 1) * bucketSize).floor() + 1;
      var rangeEnd = (i * bucketSize).floor() + 1;
      if (rangeEnd > length - 1) rangeEnd = length - 1;

      final nextStart = (i * bucketSize).floor() + 1;
      var nextEnd = ((i + 1) * bucketSize).floor() + 1;
      if (nextEnd > length - 1) nextEnd = length - 1;

      double nextAvgX;
      double nextAvgY;
      if (nextStart < nextEnd) {
        final count = nextEnd - nextStart;
        nextAvgX = (nextStart + nextEnd - 1) * 0.5;
        var sumY = 0.0;
        for (var k = nextStart; k < nextEnd; k++) {
          sumY += series[k];
        }
        nextAvgY = sumY / count;
      } else {
        nextAvgX = (length - 1).toDouble();
        nextAvgY = series[length - 1];
      }

      final prevX = prevIdx.toDouble();
      final prevY = series[prevIdx];
      final dxNext = nextAvgX - prevX;
      final dyNext = nextAvgY - prevY;

      var maxArea = -1.0;
      var bestIdx = rangeStart;
      for (var idx = rangeStart; idx < rangeEnd; idx++) {
        final y = series[idx];
        if (!y.isFinite) continue;
        final area = ((idx - prevX) * dyNext - dxNext * (y - prevY)).abs();
        if (area > maxArea) {
          maxArea = area;
          bestIdx = idx;
        }
      }

      out[i] = series[bestIdx];
      prevIdx = bestIdx;
    }

    return out;
  }
}
