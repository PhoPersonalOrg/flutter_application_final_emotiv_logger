import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/samples.dart';
import '../plot_downsample.dart';

/// Overview LOD for a finished session's `eeg.csv` (never touches SampleHub).
class OfflineEegOverview {
  const OfflineEegOverview({
    required this.bucketCount,
    required this.totalSamples,
    required this.durationSeconds,
    required this.minEnvelope,
    required this.maxEnvelope,
    required this.channelCount,
  });

  final int bucketCount;
  final int totalSamples;
  final double durationSeconds;

  /// Channel-major min envelope: `ch * bucketCount + b`.
  final Float64List minEnvelope;

  /// Channel-major max envelope: `ch * bucketCount + b`.
  final Float64List maxEnvelope;
  final int channelCount;

  double get samplesPerBucket =>
      bucketCount == 0 ? 0 : totalSamples / bucketCount;
}

/// Detail viewport series for offline scrubbing (downsampled, gap-ready).
class OfflineEegDetail {
  const OfflineEegDetail({
    required this.startSample,
    required this.endSample,
    required this.channels,
    required this.sampleRateHz,
  });

  final int startSample;
  final int endSample;
  final List<Float64List> channels;
  final double sampleRateHz;

  int get sampleCount => endSample - startSample;
  double get startSeconds => startSample / sampleRateHz;
  double get endSeconds => endSample / sampleRateHz;
}

/// Loads `eeg.csv` into overview envelopes + on-demand detail windows.
///
/// Intended only for Sessions offline review — never subscribe to SampleHub
/// and never call this while a session folder is still being written.
class OfflineEegCsvLoader {
  OfflineEegCsvLoader({
    this.overviewBuckets = 512,
    this.detailMaxPoints = 256,
    this.sampleRateHz = EegSample.nominalRateHz,
  });

  final int overviewBuckets;
  final int detailMaxPoints;
  final double sampleRateHz;

  /// Channel-major raw storage after a full parse (`ch * n + i`).
  Float64List? _data;
  int _sampleCount = 0;
  int _channelCount = EegSample.channelCount;

  int get sampleCount => _sampleCount;
  int get channelCount => _channelCount;
  bool get isLoaded => _data != null && _sampleCount > 0;

  /// Parse [eegCsvPath] fully into memory (offline / non-recording only).
  Future<OfflineEegOverview> loadFile(String eegCsvPath) async {
    final file = File(eegCsvPath);
    if (!await file.exists()) {
      throw StateError('Missing eeg.csv at $eegCsvPath');
    }
    final lines = await file
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    return loadLines(lines);
  }

  /// Test-friendly parse of already-split CSV lines (including header).
  OfflineEegOverview loadLines(List<String> lines) {
    if (lines.isEmpty) {
      _data = Float64List(0);
      _sampleCount = 0;
      return OfflineEegOverview(
        bucketCount: 0,
        totalSamples: 0,
        durationSeconds: 0,
        minEnvelope: Float64List(0),
        maxEnvelope: Float64List(0),
        channelCount: _channelCount,
      );
    }

    var start = 0;
    if (lines.first.toLowerCase().contains('wall_ms')) {
      start = 1;
    }
    final rows = <List<double>>[];
    for (var i = start; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final parts = line.split(',');
      // wall_ms,mono_us,counter,marker_hw,AF3..AF4
      if (parts.length < 4 + EegSample.channelCount) continue;
      final values = List<double>.generate(EegSample.channelCount, (ch) {
        return double.tryParse(parts[4 + ch]) ?? double.nan;
      });
      rows.add(values);
    }

    _channelCount = EegSample.channelCount;
    _sampleCount = rows.length;
    final data = Float64List(_channelCount * _sampleCount);
    for (var i = 0; i < rows.length; i++) {
      for (var ch = 0; ch < _channelCount; ch++) {
        data[ch * _sampleCount + i] = rows[i][ch];
      }
    }
    _data = data;
    return buildOverview();
  }

  OfflineEegOverview buildOverview() {
    final n = _sampleCount;
    final data = _data;
    if (data == null || n == 0) {
      return OfflineEegOverview(
        bucketCount: 0,
        totalSamples: 0,
        durationSeconds: 0,
        minEnvelope: Float64List(0),
        maxEnvelope: Float64List(0),
        channelCount: _channelCount,
      );
    }

    final buckets = math.min(overviewBuckets, n);
    final minEnv = Float64List(_channelCount * buckets);
    final maxEnv = Float64List(_channelCount * buckets);
    for (var ch = 0; ch < _channelCount; ch++) {
      final base = ch * n;
      for (var b = 0; b < buckets; b++) {
        final start = ((b * n) / buckets).floor();
        final end = (((b + 1) * n) / buckets).floor().clamp(start + 1, n);
        var lo = double.infinity;
        var hi = double.negativeInfinity;
        for (var i = start; i < end; i++) {
          final v = data[base + i];
          if (!v.isFinite) continue;
          if (v < lo) lo = v;
          if (v > hi) hi = v;
        }
        final out = ch * buckets + b;
        if (!lo.isFinite) {
          minEnv[out] = double.nan;
          maxEnv[out] = double.nan;
        } else {
          minEnv[out] = lo;
          maxEnv[out] = hi;
        }
      }
    }

    return OfflineEegOverview(
      bucketCount: buckets,
      totalSamples: n,
      durationSeconds: n / sampleRateHz,
      minEnvelope: minEnv,
      maxEnvelope: maxEnv,
      channelCount: _channelCount,
    );
  }

  /// Detail window `[startSample, endSample)` downsampled for painting.
  OfflineEegDetail fetchDetail({
    required int startSample,
    required int endSample,
  }) {
    final data = _data;
    if (data == null || _sampleCount == 0) {
      return OfflineEegDetail(
        startSample: 0,
        endSample: 0,
        channels: const [],
        sampleRateHz: sampleRateHz,
      );
    }
    final start = startSample.clamp(0, _sampleCount);
    final end = endSample.clamp(start, _sampleCount);
    final count = end - start;
    final channels = List<Float64List>.generate(_channelCount, (ch) {
      final series = Float64List(count);
      final base = ch * _sampleCount;
      for (var i = 0; i < count; i++) {
        series[i] = data[base + start + i];
      }
      return prepareChannelSeries(
        series: series,
        length: count,
        maxPoints: detailMaxPoints,
        maskPoorCq: false,
        gapAware: true,
      );
    }, growable: false);

    return OfflineEegDetail(
      startSample: start,
      endSample: end,
      channels: channels,
      sampleRateHz: sampleRateHz,
    );
  }
}
