import 'package:flutter/material.dart';

import '../core/timeline_controller.dart';
import '../core/track_interval.dart';

/// Lightweight overview strip showing interval spans + current viewport.
class OverviewIntervalStrip extends StatelessWidget {
  const OverviewIntervalStrip({
    super.key,
    required this.controller,
    required this.intervals,
    this.height = 28,
    this.color = const Color(0xFF3D5A80),
    this.viewportColor = const Color(0x66FFFFFF),
  });

  final TimelineController controller;
  final List<TrackInterval> intervals;
  final double height;
  final Color color;
  final Color viewportColor;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return SizedBox(
          height: height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              void scrub(Offset local) {
                final w = constraints.maxWidth;
                if (w <= 0) return;
                controller.scrubToFraction(local.dx / w);
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => scrub(d.localPosition),
                onHorizontalDragUpdate: (d) => scrub(d.localPosition),
                child: CustomPaint(
                  painter: _OverviewPainter(
                    controller: controller,
                    intervals: intervals,
                    color: color,
                    viewportColor: viewportColor,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _OverviewPainter extends CustomPainter {
  _OverviewPainter({
    required this.controller,
    required this.intervals,
    required this.color,
    required this.viewportColor,
  });

  final TimelineController controller;
  final List<TrackInterval> intervals;
  final Color color;
  final Color viewportColor;

  @override
  void paint(Canvas canvas, Size size) {
    final dataStart = controller.dataStart ?? controller.tStart;
    final dataEnd = controller.dataEnd ?? controller.tEnd;
    final span = (dataEnd - dataStart).clamp(1e-9, 1e12);

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF0E1218),
    );

    for (final iv in intervals) {
      final x0 = ((iv.tStart - dataStart) / span) * size.width;
      final x1 = ((iv.tEnd - dataStart) / span) * size.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x0, 4, x1, size.height - 4),
          const Radius.circular(2),
        ),
        Paint()..color = color,
      );
    }

    final vx0 = ((controller.tStart - dataStart) / span) * size.width;
    final vx1 = ((controller.tEnd - dataStart) / span) * size.width;
    canvas.drawRect(
      Rect.fromLTRB(vx0, 0, vx1, size.height),
      Paint()..color = viewportColor,
    );
  }

  @override
  bool shouldRepaint(covariant _OverviewPainter oldDelegate) {
    return oldDelegate.controller.tStart != controller.tStart ||
        oldDelegate.controller.tEnd != controller.tEnd ||
        oldDelegate.intervals != intervals;
  }
}
