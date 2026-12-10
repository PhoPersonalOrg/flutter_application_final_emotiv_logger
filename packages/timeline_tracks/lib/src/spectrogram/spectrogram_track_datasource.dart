import 'dart:typed_data';

import '../core/detail_renderer.dart';
import '../core/track_datasource.dart';
import '../core/track_interval.dart';
import 'spectrogram_result.dart';
import 'spectrogram_track_config.dart';
import 'spectrogram_track_painter.dart';
import 'stft.dart';

/// Multi-channel EEG (or other) samples used to compute spectrograms on demand.
class SpectrogramSeries {
  SpectrogramSeries({
    required this.t,
    required this.channels,
    required this.chNames,
    required this.fs,
  }) {
    if (chNames.length != channels.length) {
      throw ArgumentError('chNames length must match channels length');
    }
    for (final ch in channels) {
      if (ch.length != t.length) {
        throw ArgumentError('All channels must match t.length');
      }
    }
  }

  final Float64List t;
  final List<Float64List> channels;
  final List<String> chNames;
  final double fs;

  (double, double) get timeRange {
    if (t.isEmpty) return (0.0, 1.0);
    return (t.first, t.last <= t.first ? t.first + 1e-6 : t.last);
  }
}

/// SPECTROGRAM track datasource: STFT over windowed samples.
class SpectrogramTrackDatasource extends TrackDatasource {
  factory SpectrogramTrackDatasource({
    required SpectrogramSeries series,
    SpectrogramTrackConfig? config,
    String? id,
    List<TrackInterval>? overview,
    SpectrogramResult? precomputed,
  }) {
    final cfg = config ?? SpectrogramTrackConfig();
    return SpectrogramTrackDatasource._(
      series: series,
      config: cfg,
      id: id ?? 'SPECTROGRAM',
      overview: overview,
      precomputed: precomputed,
    );
  }

  SpectrogramTrackDatasource._({
    required this.series,
    required this.config,
    required this.id,
    List<TrackInterval>? overview,
    SpectrogramResult? precomputed,
  })  : _overview = overview ?? _defaultOverview(series),
        _renderer = SpectrogramDetailRenderer(config: config),
        _precomputed = precomputed;

  final SpectrogramSeries series;
  final SpectrogramTrackConfig config;
  final List<TrackInterval> _overview;
  final SpectrogramDetailRenderer _renderer;
  final SpectrogramResult? _precomputed;

  @override
  final String id;

  @override
  String get title => id;

  @override
  (double, double) get totalRange => series.timeRange;

  @override
  List<TrackInterval> overviewIntervals() => _overview;

  @override
  DetailRenderer get renderer => _renderer;

  @override
  Future<Object?> fetchDetailed(TrackInterval interval) async {
    return buildDetail(interval.tStart, interval.tEnd);
  }

  @override
  Future<Object?> fetchViewport(double start, double end) async {
    return buildDetail(start, end);
  }

  SpectrogramDetailData? buildDetail(double tStart, double tEnd) {
    if (_precomputed != null) {
      return SpectrogramDetailData(result: _precomputed);
    }
    if (series.t.isEmpty) return null;

    // Find sample indices covering the window (with nperseg pad context).
    var lo = 0;
    var hi = series.t.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (series.t[mid] < tStart) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var start = lo;
    lo = start;
    hi = series.t.length;
    final endExclusive = tEnd + 1e-3;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (series.t[mid] <= endExclusive) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var end = lo;
    if (end <= start) return null;

    // Expand left for STFT context when possible.
    final context = config.liveMode
        ? (config.nperseg ~/ 2)
        : config.nperseg;
    start = (start - context).clamp(0, series.t.length);
    if (end - start < 8) return null;

    final sliced = <Float64List>[
      for (final ch in series.channels)
        Float64List.fromList(ch.sublist(start, end)),
    ];
    final t0 = series.t[start];
    final result = computeSpectrogram(
      samples2d: sliced,
      chNames: series.chNames,
      fs: series.fs,
      tUnixStart: t0,
      nperseg: config.nperseg,
      noverlap: config.noverlap,
      liveMode: config.liveMode,
      picks: config.groupChannels,
    );
    if (result == null) return null;
    return SpectrogramDetailData(result: result);
  }

  static List<TrackInterval> _defaultOverview(SpectrogramSeries series) {
    final range = series.timeRange;
    return [
      TrackInterval(
        tStart: range.$1,
        tDuration: range.$2 - range.$1,
        meta: const {'label': 'SPECTROGRAM'},
      ),
    ];
  }
}
