import 'detail_renderer.dart';
import 'track_interval.dart';

/// Overview + detail provider for one timeline track.
///
/// Mirrors pyPhoTimeline `TrackDatasource`: cheap overview intervals plus
/// viewport/interval-driven detail fetch for the painter.
abstract class TrackDatasource {
  String get id;

  /// Total data extent in Unix seconds `(start, end)`.
  (double, double) get totalRange;

  /// Coarse overview rectangles for the track (and optional strip).
  List<TrackInterval> overviewIntervals();

  /// Intervals overlapping `[windowStart, windowEnd]`.
  List<TrackInterval> intervalsInWindow(double windowStart, double windowEnd) {
    return overviewIntervals()
        .where((i) => i.overlaps(windowStart, windowEnd))
        .toList(growable: false);
  }

  /// Fetch detail for a single overview interval (offline path).
  Future<Object?> fetchDetailed(TrackInterval interval);

  /// Fetch detail for an arbitrary viewport (live / prefer-viewport path).
  Future<Object?> fetchViewport(double start, double end) {
    return fetchDetailed(
      TrackInterval(tStart: start, tDuration: (end - start).clamp(1e-6, 1e12)),
    );
  }

  String cacheKey(TrackInterval interval) =>
      '$id:${interval.tStart}:${interval.tDuration}';

  DetailRenderer get renderer;

  /// Optional display title for the track pane header.
  String get title => id;
}
