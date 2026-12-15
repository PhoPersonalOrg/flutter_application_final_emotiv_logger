import 'dart:typed_data';

import '../core/detail_renderer.dart';
import '../core/track_datasource.dart';
import '../core/track_interval.dart';
import '../util/downsample.dart';
import 'eeg_track_config.dart';
import 'eeg_track_painter.dart';

/// Multi-channel EEG on a shared Unix-seconds time base.
class EegSeries {
  EegSeries({required this.t, required Map<String, Float64List> channels})
      : channels = Map<String, Float64List>.unmodifiable(channels) {
    for (final entry in this.channels.entries) {
      if (entry.value.length != t.length) {
        throw ArgumentError('Channel ${entry.key} length ${entry.value.length} != t.length ${t.length}');
      }
    }
  }

  final Float64List t;
  final Map<String, Float64List> channels;

  bool get isEmpty => t.isEmpty;

  (double, double) get timeRange {
    if (t.isEmpty) return (0.0, 1.0);
    return (t.first, t.last <= t.first ? t.first + 1e-6 : t.last);
  }
}

/// EEG waveform track: overview span plus a downsampled stacked-lane detail.
class EegTrackDatasource extends TrackDatasource {
  EegTrackDatasource({
    required this.series,
    this.config = const EegTrackConfig(),
    String? id,
    List<TrackInterval>? overview,
  })  : id = id ?? 'EEG',
        _overview = overview ?? _defaultOverview(series, id ?? 'EEG'),
        _renderer = EegDetailRenderer(config: config);

  final EegSeries series;
  final EegTrackConfig config;
  final List<TrackInterval> _overview;
  final EegDetailRenderer _renderer;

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
  Future<Object?> fetchDetailed(TrackInterval interval) async => buildDetail(interval.tStart, interval.tEnd);

  @override
  Future<Object?> fetchViewport(double start, double end) async => buildDetail(start, end);

  EegDetailData? buildDetail(double tStart, double tEnd) => buildEegDetail(series: series, config: config, tStart: tStart, tEnd: tEnd);

  static List<TrackInterval> _defaultOverview(EegSeries series, String label) {
    final range = series.timeRange;
    return [TrackInterval(tStart: range.$1, tDuration: range.$2 - range.$1, meta: {'label': label})];
  }
}

/// Window slice + per-channel downsample used by offline and live EEG tracks.
EegDetailData? buildEegDetail({
  required EegSeries series,
  required EegTrackConfig config,
  required double tStart,
  required double tEnd,
}) {
  if (series.isEmpty) return null;
  final (lo, hi) = sliceIndexRange(series.t, tStart, tEnd);
  if (hi <= lo) return null;
  final n = hi - lo;
  final tSlice = Float64List(n);
  for (var i = 0; i < n; i++) {
    tSlice[i] = series.t[lo + i];
  }
  final preferred = [
    ...config.preferredChannels,
    ...series.channels.keys.where((k) => !config.preferredChannels.contains(k)),
  ];
  final names = preferred.where(series.channels.containsKey).toList(growable: false);
  if (names.isEmpty) return null;
  final channelSlices = <String, Float64List>{};
  for (final name in names) {
    final src = series.channels[name]!;
    final slice = Float64List(n);
    for (var i = 0; i < n; i++) {
      slice[i] = src[lo + i];
    }
    channelSlices[name] = slice;
  }
  final indices = downsampleIndicesForRate(t: tSlice, maxPointsPerSecond: config.maxPointsPerSecond);
  if (indices.length == n) {
    return EegDetailData(t: tSlice, channels: channelSlices, channelNames: names);
  }
  final chDown = <String, Float64List>{};
  for (final e in channelSlices.entries) {
    chDown[e.key] = gather(e.value, indices);
  }
  return EegDetailData(t: gather(tSlice, indices), channels: chDown, channelNames: names);
}
