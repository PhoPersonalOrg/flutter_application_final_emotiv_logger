import 'package:flutter/foundation.dart';

/// Shared Unix-seconds viewport for a stack of timeline tracks.
///
/// Mirrors pyPhoTimeline's synchronized plot X axis: pan/zoom updates here
/// and every track re-queries detail for the new window.
class TimelineController extends ChangeNotifier {
  TimelineController({
    double tStart = 0,
    double tEnd = 1,
    this.followLive = false,
    this.followWindowSeconds = 60,
    this.showNowLine = false,
  })  : _tStart = tStart,
        _tEnd = tEnd <= tStart ? tStart + 1 : tEnd;

  double _tStart;
  double _tEnd;

  /// When true, [jumpFollow] keeps a fixed-width window ending at [dataEnd].
  bool followLive;

  /// Visible window used by [jumpFollow] and the live viewer.
  double followWindowSeconds;

  /// Draw a vertical line at [dataEnd] in each track pane.
  bool showNowLine;

  /// Bumped by [notifyDataChanged] so panes refetch without moving the window.
  int dataRevision = 0;

  double get tStart => _tStart;
  double get tEnd => _tEnd;
  double get duration => _tEnd - _tStart;

  /// Inclusive total data range (optional; used for clamp / overview).
  double? dataStart;
  double? dataEnd;

  void setViewport(double start, double end, {bool notify = true}) {
    if (end <= start) {
      end = start + 1e-6;
    }
    if (dataStart != null && dataEnd != null) {
      final span = end - start;
      final total = dataEnd! - dataStart!;
      if (span >= total) {
        start = dataStart!;
        end = dataEnd!;
      } else {
        if (start < dataStart!) {
          start = dataStart!;
          end = start + span;
        }
        if (end > dataEnd!) {
          end = dataEnd!;
          start = end - span;
        }
      }
    }
    if (start == _tStart && end == _tEnd) return;
    _tStart = start;
    _tEnd = end;
    if (notify) notifyListeners();
  }

  void panByFraction(double dxFrac) {
    followLive = false;
    final delta = dxFrac * duration;
    setViewport(_tStart - delta, _tEnd - delta);
  }

  void zoomAbout(double centerUnix, double factor) {
    followLive = false;
    final f = factor.clamp(0.05, 20.0);
    final left = (centerUnix - _tStart) * f;
    final right = (_tEnd - centerUnix) * f;
    setViewport(centerUnix - left, centerUnix + right);
  }

  /// Place the current window so [fraction] of the data span is its center.
  void scrubToFraction(double fraction) {
    followLive = false;
    final start = dataStart ?? _tStart;
    final end = dataEnd ?? _tEnd;
    final span = end - start;
    if (span <= 1e-6) return;
    final center = start + fraction.clamp(0.0, 1.0) * span;
    final half = duration / 2;
    setViewport(center - half, center + half);
  }

  /// Snap the viewport to the last [followWindowSeconds] of data.
  void jumpFollow() {
    final end = dataEnd;
    if (end == null) return;
    final window = followWindowSeconds <= 0 ? 60.0 : followWindowSeconds;
    setViewport(end - window, end);
  }

  void enableFollow({double? windowSeconds}) {
    if (windowSeconds != null && windowSeconds > 0) {
      followWindowSeconds = windowSeconds;
    }
    followLive = true;
    jumpFollow();
  }

  void notifyDataChanged() {
    dataRevision++;
    notifyListeners();
  }

  /// Maps Unix time to a horizontal pixel in a plot of [plotWidth].
  double timeToX(double t, double plotWidth) {
    if (duration <= 0) return 0;
    return ((t - _tStart) / duration) * plotWidth;
  }

  /// Maps a plot-local X pixel to Unix time.
  double xToTime(double x, double plotWidth) {
    if (plotWidth <= 0) return _tStart;
    return _tStart + (x / plotWidth) * duration;
  }
}
