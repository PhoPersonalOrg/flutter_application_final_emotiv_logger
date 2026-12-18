import 'package:flutter/material.dart';

import '../core/detail_renderer.dart';
import '../core/plot_insets.dart';
import '../core/timeline_controller.dart';
import '../core/timeline_track_host.dart';
import '../core/track_interval.dart';
import 'datetime_axis_bar.dart';

/// One track row: title + detail [CustomPaint] driven by the shared viewport.
class TrackPane extends StatefulWidget {
  const TrackPane({
    super.key,
    required this.handle,
    required this.controller,
    this.enablePan = true,
    this.onClose,
  });

  final TrackHandle handle;
  final TimelineController controller;
  final VoidCallback? onClose;

  /// Horizontal drag pans the shared viewport. [TimelineView] turns this off
  /// and handles pan/pinch for the whole stack.
  final bool enablePan;

  @override
  State<TrackPane> createState() => _TrackPaneState();
}

class _TrackPaneState extends State<TrackPane> {
  Object? _detail;
  TrackInterval? _interval;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onViewport);
    _reload();
  }

  @override
  void didUpdateWidget(covariant TrackPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onViewport);
      widget.controller.addListener(_onViewport);
      _reload();
    } else if (oldWidget.handle.id != widget.handle.id) {
      _reload();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onViewport);
    super.dispose();
  }

  void _onViewport() => _reload();

  Future<void> _reload() async {
    final gen = ++_gen;
    final start = widget.controller.tStart;
    final end = widget.controller.tEnd;
    final interval = TrackInterval(
      tStart: start,
      tDuration: (end - start).clamp(1e-6, 1e12),
    );
    final detail = await widget.handle.datasource.fetchViewport(start, end);
    if (!mounted || gen != _gen) return;
    setState(() {
      _interval = interval;
      _detail = detail;
    });
  }

  Widget _maybePan(BuildContext context, Widget child) {
    if (!widget.enablePan) return child;
    return GestureDetector(
      onHorizontalDragUpdate: (d) {
        final box = context.findRenderObject() as RenderBox?;
        final w = (box?.size.width ?? 1).clamp(1.0, 1e6);
        widget.controller.panByFraction(d.delta.dx / w);
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final interval = _interval ??
        TrackInterval(
          tStart: widget.controller.tStart,
          tDuration: widget.controller.duration,
        );
    return Container(
      decoration: BoxDecoration(border: Border(left: BorderSide(color: widget.handle.color, width: 3))),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 0, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.handle.datasource.title,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(color: const Color(0xFFB0BEC5)),
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: 'Close track',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, size: 16, color: Color(0xFF90A4AE)),
                ),
            ],
          ),
        ),
        SizedBox(
          height: widget.handle.height,
          child: _maybePan(
            context,
            CustomPaint(
              painter: _TrackPanePainter(
                controller: widget.controller,
                interval: interval,
                detail: _detail,
                renderer: widget.handle.datasource.renderer,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    ),
    );
  }
}

class _TrackPanePainter extends CustomPainter {
  _TrackPanePainter({
    required this.controller,
    required this.interval,
    required this.detail,
    required this.renderer,
  });

  final TimelineController controller;
  final TrackInterval interval;
  final Object? detail;
  final DetailRenderer renderer;

  @override
  void paint(Canvas canvas, Size size) {
    renderer.paint(
      TrackPaintContext(
        canvas: canvas,
        size: size,
        controller: controller,
        labelGutterWidth: TimelinePlotInsets.labelGutterWidth,
        rightPad: TimelinePlotInsets.rightPad,
      ),
      interval,
      detail,
    );
    paintDateTimeAxisGrid(canvas, size, controller);
    if (!controller.showNowLine) return;
    final now = controller.dataEnd;
    if (now == null || now < controller.tStart || now > controller.tEnd) return;
    final plotWidth = (size.width - TimelinePlotInsets.labelGutterWidth - TimelinePlotInsets.rightPad)
        .clamp(1.0, size.width);
    final x = TimelinePlotInsets.labelGutterWidth + controller.timeToX(now, plotWidth);
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = const Color(0xCCFFFFFF)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _TrackPanePainter oldDelegate) {
    return oldDelegate.detail != detail ||
        oldDelegate.renderer != renderer ||
        oldDelegate.controller.tStart != controller.tStart ||
        oldDelegate.controller.tEnd != controller.tEnd ||
        oldDelegate.controller.dataEnd != controller.dataEnd ||
        oldDelegate.controller.showNowLine != controller.showNowLine;
  }
}
