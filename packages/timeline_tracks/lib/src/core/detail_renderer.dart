import 'dart:ui';

import 'timeline_controller.dart';
import 'track_interval.dart';

/// Paint context for a single track detail pass.
class TrackPaintContext {
  const TrackPaintContext({
    required this.canvas,
    required this.size,
    required this.controller,
    required this.labelGutterWidth,
    required this.rightPad,
  });

  final Canvas canvas;
  final Size size;
  final TimelineController controller;
  final double labelGutterWidth;
  final double rightPad;

  double get plotWidth =>
      (size.width - labelGutterWidth - rightPad).clamp(1.0, size.width);

  double get plotLeft => labelGutterWidth;

  double timeToX(double t) => plotLeft + controller.timeToX(t, plotWidth);

  /// Maps a normalized lane Y in `[0,1]` (0=bottom of track, 1=top) to canvas Y.
  ///
  /// pyPhoTimeline PlotItems use Y∈[0,1] with 0 at the bottom; Flutter canvas
  /// grows downward, so this flips the axis.
  double normYToCanvas(double yNorm) => size.height * (1.0 - yNorm);
}

/// Paints detail overlays for one track into a [TrackPaintContext].
///
/// Mirrors pyPhoTimeline `DetailRenderer.render_detail` / `clear_detail`.
abstract class DetailRenderer {
  /// Paint [detail] for [interval]. Return opaque paint handles if useful for
  /// incremental clear; may return an empty list when painting is immediate.
  List<Object> paint(
    TrackPaintContext ctx,
    TrackInterval interval,
    Object? detail,
  );

  void clear(TrackPaintContext ctx, List<Object> items) {}

  /// Optional bounds `(xMin, xMax, yMin, yMax)` in data space.
  (double, double, double, double)? bounds(
    TrackInterval interval,
    Object? detail,
  ) {
    return (interval.tStart, interval.tEnd, 0, 1);
  }
}
