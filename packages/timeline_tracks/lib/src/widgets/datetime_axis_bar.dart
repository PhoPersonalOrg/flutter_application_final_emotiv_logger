import 'package:flutter/material.dart';

import '../axis/datetime_axis.dart';
import '../core/plot_insets.dart';
import '../core/timeline_controller.dart';

/// Pinned datetime axis for the shared timeline viewport.
class DateTimeAxisBar extends StatelessWidget {
  const DateTimeAxisBar({
    super.key,
    required this.controller,
    this.height = 36,
  });

  final TimelineController controller;
  final double height;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(
            painter: _DateTimeAxisPainter(controller: controller),
            child: const SizedBox.expand(),
          ),
        );
      },
    );
  }
}

/// Vertical day/hour/minute lines for one track pane.
void paintDateTimeAxisGrid(Canvas canvas, Size size, TimelineController controller) {
  final plotWidth = (size.width - TimelinePlotInsets.labelGutterWidth - TimelinePlotInsets.rightPad)
      .clamp(1.0, size.width);
  final ticks = layoutDateTimeAxis(
    tStart: controller.tStart,
    tEnd: controller.tEnd,
    plotWidth: plotWidth,
    measureLabel: _cachedMeasure(),
  );
  final detail = Paint()
    ..color = dateTimeAxisDetailLineColor
    ..strokeWidth = 1;
  final contextLine = Paint()
    ..color = dateTimeAxisContextLineColor
    ..strokeWidth = 1;
  for (final tick in ticks) {
    if (!tick.drawLine) continue;
    final x = TimelinePlotInsets.labelGutterWidth + controller.timeToX(tick.unix, plotWidth);
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      tick.rank == DateTimeAxisRank.context ? contextLine : detail,
    );
  }
}

class _DateTimeAxisPainter extends CustomPainter {
  _DateTimeAxisPainter({required this.controller});

  final TimelineController controller;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF12171E));
    final plotLeft = TimelinePlotInsets.labelGutterWidth;
    final plotWidth = (size.width - plotLeft - TimelinePlotInsets.rightPad).clamp(1.0, size.width);
    final ticks = layoutDateTimeAxis(
      tStart: controller.tStart,
      tEnd: controller.tEnd,
      plotWidth: plotWidth,
      measureLabel: _cachedMeasure(),
    );

    for (final tick in ticks) {
      if (!tick.drawLine) continue;
      final x = plotLeft + controller.timeToX(tick.unix, plotWidth);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = tick.rank == DateTimeAxisRank.context
              ? dateTimeAxisContextLineColor
              : dateTimeAxisDetailLineColor
          ..strokeWidth = 1,
      );
    }

    final text = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(plotLeft, 0, plotWidth, size.height));
    for (final tick in ticks) {
      if (!tick.hasLabel) continue;
      text.text = TextSpan(
        text: tick.label,
        style: dateTimeAxisTextStyle.copyWith(
          color: tick.rank == DateTimeAxisRank.context ? const Color(0xFFECEFF1) : const Color(0xFF90A4AE),
        ),
      );
      text.layout();
      text.paint(canvas, Offset(plotLeft + tick.labelLeft, (size.height - text.height) / 2));
    }
    canvas.restore();
    text.dispose();
  }

  @override
  bool shouldRepaint(covariant _DateTimeAxisPainter oldDelegate) {
    return oldDelegate.controller.tStart != controller.tStart ||
        oldDelegate.controller.tEnd != controller.tEnd;
  }
}

double Function(String text) _cachedMeasure() {
  final cache = <String, double>{};
  return (text) => cache.putIfAbsent(text, () => measureDateTimeAxisLabel(text));
}
