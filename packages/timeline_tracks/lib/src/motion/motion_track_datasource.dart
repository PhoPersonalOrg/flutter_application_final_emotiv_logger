import 'dart:typed_data';

import '../core/detail_renderer.dart';
import '../core/track_datasource.dart';
import '../core/track_interval.dart';
import '../util/downsample.dart';
import 'motion_series.dart';
import 'motion_track_config.dart';
import 'motion_track_painter.dart';

/// MOTION track: overview span + windowed / downsampled multi-channel detail.
class MotionTrackDatasource extends TrackDatasource {
  MotionTrackDatasource({
    required this.series,
    this.config = const MotionTrackConfig(),
    String? id,
    List<TrackInterval>? overview,
  })  : id = id ?? 'MOTION',
        _overview = overview ?? _defaultOverview(series),
        _renderer = MotionDetailRenderer(config: config);

  final MotionSeries series;
  final MotionTrackConfig config;
  final List<TrackInterval> _overview;
  final MotionDetailRenderer _renderer;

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

  /// Synchronous detail builder used by widgets and tests.
  MotionDetailData? buildDetail(double tStart, double tEnd) {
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
    final names = preferred
        .where(series.channels.containsKey)
        .where(config.isVisible)
        .toList(growable: false);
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

    final indices = downsampleIndicesForRate(
      t: tSlice,
      maxPointsPerSecond: config.maxPointsPerSecond,
    );
    if (indices.length == n) {
      return MotionDetailData(
        t: tSlice,
        channels: channelSlices,
        channelNames: names,
      );
    }

    final tDown = gather(tSlice, indices);
    final chDown = <String, Float64List>{};
    for (final e in channelSlices.entries) {
      chDown[e.key] = gather(e.value, indices);
    }
    return MotionDetailData(
      t: tDown,
      channels: chDown,
      channelNames: names,
    );
  }

  static List<TrackInterval> _defaultOverview(MotionSeries series) {
    final range = series.timeRange;
    return [
      TrackInterval(
        tStart: range.$1,
        tDuration: range.$2 - range.$1,
        meta: const {'label': 'MOTION'},
      ),
    ];
  }
}
