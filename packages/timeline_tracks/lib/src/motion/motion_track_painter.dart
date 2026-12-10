import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/detail_renderer.dart';
import '../core/timeline_controller.dart';
import '../core/track_interval.dart';
import 'motion_normalize.dart';
import 'motion_track_config.dart';

/// Detail payload painted by [MotionDetailRenderer].
class MotionDetailData {
  const MotionDetailData({
    required this.t,
    required this.channels,
    required this.channelNames,
  });

  final Float64List t;
  final Map<String, Float64List> channels;
  final List<String> channelNames;
}

/// Stacked multi-channel MOTION detail painter (pyPhoTimeline parity).
class MotionDetailRenderer extends DetailRenderer {
  MotionDetailRenderer({this.config = const MotionTrackConfig()});

  final MotionTrackConfig config;

  @override
  List<Object> paint(
    TrackPaintContext ctx,
    TrackInterval interval,
    Object? detail,
  ) {
    final data = detail is MotionDetailData ? detail : null;
    final canvas = ctx.canvas;
    final size = ctx.size;

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = config.backgroundColor,
    );

    if (data == null || data.t.isEmpty || data.channelNames.isEmpty) {
      return const [];
    }

    final names = data.channelNames
        .where(config.isVisible)
        .where(data.channels.containsKey)
        .toList(growable: false);
    if (names.isEmpty) return const [];

    final ranges = computeChannelRanges(
      channels: data.channels,
      paintOrder: names,
      mode: config.normalizationMode,
      groups: config.normalizationGroups,
    );

    final laneH = 1.0 / names.length;
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );

    for (var i = 0; i < names.length; i++) {
      final name = names[i];
      final series = data.channels[name]!;
      final range = ranges[name] ?? (0.0, 1.0);
      final laneBottom = 1.0 - (i + 1) * laneH;
      final laneTop = 1.0 - i * laneH;
      final mid = (laneBottom + laneTop) / 2;

      final sepY = ctx.normYToCanvas(laneTop);
      canvas.drawLine(
        Offset(ctx.plotLeft, sepY),
        Offset(ctx.plotLeft + ctx.plotWidth, sepY),
        Paint()
          ..color = const Color(0x22FFFFFF)
          ..strokeWidth = 1,
      );

      final path = Path();
      var started = false;
      for (var k = 0; k < data.t.length; k++) {
        final x = ctx.timeToX(data.t[k]);
        final u = normalizeToUnit(series[k], range);
        final yNorm = laneBottom + 0.1 * laneH + u * (0.8 * laneH);
        final y = ctx.normYToCanvas(yNorm);
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
      }

      final color = config.channelColors[i % config.channelColors.length];
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = config.penWidth
          ..isAntiAlias = true,
      );

      textPainter.text = TextSpan(
        text: name,
        style: TextStyle(
          color: color.withValues(alpha: 0.9),
          fontSize: 9,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      textPainter.layout(maxWidth: config.labelGutterWidth - 2);
      textPainter.paint(
        canvas,
        Offset(2, ctx.normYToCanvas(mid) - textPainter.height / 2),
      );
    }

    return const [];
  }
}

/// Convenience [CustomPainter] wrapping [MotionDetailRenderer].
class MotionTrackPainter extends CustomPainter {
  MotionTrackPainter({
    required this.controller,
    required this.interval,
    required this.detail,
    this.config = const MotionTrackConfig(),
  });

  final TimelineController controller;
  final TrackInterval interval;
  final MotionDetailData? detail;
  final MotionTrackConfig config;

  @override
  void paint(Canvas canvas, Size size) {
    MotionDetailRenderer(config: config).paint(
      TrackPaintContext(
        canvas: canvas,
        size: size,
        controller: controller,
        labelGutterWidth: config.labelGutterWidth,
        rightPad: config.rightPad,
      ),
      interval,
      detail,
    );
  }

  @override
  bool shouldRepaint(covariant MotionTrackPainter oldDelegate) {
    return oldDelegate.detail != detail ||
        oldDelegate.interval.tStart != interval.tStart ||
        oldDelegate.interval.tDuration != interval.tDuration ||
        oldDelegate.controller.tStart != controller.tStart ||
        oldDelegate.controller.tEnd != controller.tEnd;
  }
}
