import 'package:flutter/material.dart';

import '../core/plot_insets.dart';
import '../core/timeline_controller.dart';
import '../core/timeline_track_host.dart';
import 'datetime_axis_bar.dart';
import 'overview_interval_strip.dart';
import 'track_pane.dart';

/// Stacked multi-track timeline host widget.
///
/// Mirrors pyPhoTimeline `SimpleTimelineWidget` at a Flutter-native level:
/// shared [TimelineController] X axis, vertical track panes, optional overview.
class TimelineView extends StatelessWidget {
  const TimelineView({
    super.key,
    required this.host,
    this.showOverview = true,
    this.showDateTimeAxis = true,
    this.backgroundColor = const Color(0xFF0A0D12),
    this.onCloseTrack,
  });

  final TimelineTrackHost host;
  final bool showOverview;

  /// When false, the host app draws its own [DateTimeAxisBar].
  final bool showDateTimeAxis;
  final Color backgroundColor;

  /// Removes a track from the host. Null hides the close button.
  final void Function(String id)? onCloseTrack;

  TimelineController get controller => host.controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([host, controller]),
      builder: (context, _) {
        final intervals = [
          for (final t in host.tracks) ...t.datasource.overviewIntervals(),
        ];
        return ColoredBox(
          color: backgroundColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showOverview)
                OverviewIntervalStrip(
                  controller: controller,
                  intervals: intervals,
                ),
              Expanded(
                child: _TimelineGestureSurface(
                  controller: controller,
                  child: ListView(
                    children: [
                      for (final handle in host.tracks)
                        if (!handle.collapsed)
                          TrackPane(
                            key: ValueKey(handle.id),
                            handle: handle,
                            controller: controller,
                            enablePan: false,
                            onClose: onCloseTrack == null ? null : () => onCloseTrack!(handle.id),
                          ),
                    ],
                  ),
                ),
              ),
              if (showDateTimeAxis) DateTimeAxisBar(controller: controller),
            ],
          ),
        );
      },
    );
  }
}

/// One-finger horizontal pan and two-finger / trackpad pinch zoom.
///
/// A [Listener] does not win the gesture arena, so the vertical [ListView]
/// can still scroll.
class _TimelineGestureSurface extends StatefulWidget {
  const _TimelineGestureSurface({required this.controller, required this.child});

  final TimelineController controller;
  final Widget child;

  @override
  State<_TimelineGestureSurface> createState() => _TimelineGestureSurfaceState();
}

class _TimelineGestureSurfaceState extends State<_TimelineGestureSurface> {
  final Map<int, Offset> _pointers = {};
  double? _lastSpan;
  double _panZoomScale = 1;

  void _panBy(double dx) {
    final box = context.findRenderObject() as RenderBox?;
    final w = (box?.size.width ?? 1).clamp(1.0, 1e6);
    widget.controller.panByFraction(dx / w);
  }

  void _zoomAt(Offset local, double factor) {
    final box = context.findRenderObject() as RenderBox?;
    final width = (box?.size.width ?? 1).clamp(1.0, 1e6);
    const gutter = TimelinePlotInsets.labelGutterWidth;
    const rightPad = TimelinePlotInsets.rightPad;
    final plotW = (width - gutter - rightPad).clamp(1.0, width);
    final plotX = (local.dx - gutter).clamp(0.0, plotW);
    final t = widget.controller.xToTime(plotX, plotW);
    widget.controller.zoomAbout(t, factor);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) => _pointers[e.pointer] = e.localPosition,
      onPointerMove: (e) {
        final prev = _pointers[e.pointer];
        _pointers[e.pointer] = e.localPosition;
        if (prev == null) return;
        if (_pointers.length == 1) {
          final dx = e.localPosition.dx - prev.dx;
          final dy = e.localPosition.dy - prev.dy;
          if (dx.abs() > dy.abs() && dx.abs() > 0.5) _panBy(dx);
        } else if (_pointers.length >= 2) {
          final pts = _pointers.values.toList(growable: false);
          final span = (pts[0] - pts[1]).distance;
          final focal = Offset((pts[0].dx + pts[1].dx) / 2, (pts[0].dy + pts[1].dy) / 2);
          if (_lastSpan != null && _lastSpan! > 1 && span > 1) {
            _zoomAt(focal, _lastSpan! / span);
          }
          _lastSpan = span;
        }
      },
      onPointerUp: (e) {
        _pointers.remove(e.pointer);
        if (_pointers.length < 2) _lastSpan = null;
      },
      onPointerCancel: (e) {
        _pointers.remove(e.pointer);
        if (_pointers.length < 2) _lastSpan = null;
      },
      onPointerPanZoomStart: (_) => _panZoomScale = 1,
      onPointerPanZoomUpdate: (e) {
        if (e.panDelta.dx != 0) _panBy(e.panDelta.dx);
        if (_panZoomScale > 0 && (e.scale - 1).abs() > 0.001 && e.scale > 0) {
          final delta = e.scale / _panZoomScale;
          _panZoomScale = e.scale;
          _zoomAt(e.localPosition, 1 / delta);
        }
      },
      child: widget.child,
    );
  }
}
