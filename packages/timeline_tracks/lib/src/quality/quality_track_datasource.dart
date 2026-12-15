import 'dart:typed_data';

import '../core/detail_renderer.dart';
import '../core/track_datasource.dart';
import '../core/track_interval.dart';
import '../util/downsample.dart';
import 'quality_track_painter.dart';

/// Contact-quality grades on a shared Unix-seconds time base.
class QualitySeries {
  QualitySeries({required this.t, required Map<String, Float64List> channels})
      : channels = Map<String, Float64List>.unmodifiable(channels);

  final Float64List t;
  final Map<String, Float64List> channels;

  bool get isEmpty => t.isEmpty;

  (double, double) get timeRange {
    if (t.isEmpty) return (0.0, 1.0);
    return (t.first, t.last <= t.first ? t.first + 1e-6 : t.last);
  }
}

/// eQuality track: coarse overview plus a stepped grade heatmap.
class QualityTrackDatasource extends TrackDatasource {
  QualityTrackDatasource({required this.series, String? id, this.maxPointsPerSecond = 16, List<String>? channels})
      : id = id ?? 'EEGQ',
        preferredChannels = channels ?? const [
          'AF3', 'F7', 'F3', 'FC5', 'T7', 'P7', 'O1', 'O2', 'P8', 'T8', 'FC6', 'F4', 'F8', 'AF4',
        ],
        _renderer = QualityDetailRenderer();

  final QualitySeries series;
  final double maxPointsPerSecond;
  final List<String> preferredChannels;
  final QualityDetailRenderer _renderer;

  @override
  final String id;

  @override
  String get title => id;

  @override
  (double, double) get totalRange => series.timeRange;

  @override
  List<TrackInterval> overviewIntervals() {
    final range = series.timeRange;
    return [TrackInterval(tStart: range.$1, tDuration: range.$2 - range.$1, meta: {'label': id})];
  }

  @override
  DetailRenderer get renderer => _renderer;

  @override
  Future<Object?> fetchDetailed(TrackInterval interval) async => buildDetail(interval.tStart, interval.tEnd);

  @override
  Future<Object?> fetchViewport(double start, double end) async => buildDetail(start, end);

  QualityDetailData? buildDetail(double tStart, double tEnd) {
    return buildQualityDetail(
      series: series,
      preferredChannels: preferredChannels,
      maxPointsPerSecond: maxPointsPerSecond,
      tStart: tStart,
      tEnd: tEnd,
    );
  }
}

QualityDetailData? buildQualityDetail({
  required QualitySeries series,
  required List<String> preferredChannels,
  required double maxPointsPerSecond,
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
    ...preferredChannels,
    ...series.channels.keys.where((k) => !preferredChannels.contains(k)),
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
  final indices = downsampleIndicesForRate(t: tSlice, maxPointsPerSecond: maxPointsPerSecond);
  if (indices.length == n) {
    return QualityDetailData(t: tSlice, channels: channelSlices, channelNames: names);
  }
  final chDown = <String, Float64List>{};
  for (final e in channelSlices.entries) {
    chDown[e.key] = gather(e.value, indices);
  }
  return QualityDetailData(t: gather(tSlice, indices), channels: chDown, channelNames: names);
}
