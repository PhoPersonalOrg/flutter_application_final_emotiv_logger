import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/detail_renderer.dart';
import '../core/timeline_controller.dart';
import '../core/track_interval.dart';

/// Contact-quality grades painted as one row per electrode.
class QualityDetailData {
  const QualityDetailData({
    required this.t,
    required this.channels,
    required this.channelNames,
  });

  final Float64List t;
  final Map<String, Float64List> channels;
  final List<String> channelNames;
}

/// Discrete CQ colors for grades 0..4 (0 = no signal).
const List<Color> kQualityGradeColors = [
  Color(0xFF1B1E24),
  Color(0xFFE53935),
  Color(0xFFFFA726),
  Color(0xFFFFEE58),
  Color(0xFF66BB6A),
];

Color qualityGradeColor(double value) {
  if (value.isNaN || value < 0) return const Color(0xFF101318);
  final g = value.round().clamp(0, 4);
  return kQualityGradeColors[g];
}

/// Continuous 0..8 contact quality: low red, mid yellow, high green.
Color qualityContinuousColor(double value) {
  if (value.isNaN || value < 0) return const Color(0xFF101318);
  final t = (value / 8.0).clamp(0.0, 1.0);
  const low = Color(0xFFE53935);
  const mid = Color(0xFFFFEE58);
  const high = Color(0xFF66BB6A);
  if (t <= 0.5) return Color.lerp(low, mid, t / 0.5)!;
  return Color.lerp(mid, high, (t - 0.5) / 0.5)!;
}

/// Heatmap of contact-quality grades, one row per channel.
class QualityDetailRenderer extends DetailRenderer {
  QualityDetailRenderer({this.backgroundColor = const Color(0xFF14181F), this.labelGutterWidth = 34, this.rightPad = 6, this.colorForValue});

  final Color backgroundColor;
  final double labelGutterWidth;
  final double rightPad;

  /// Null keeps the discrete 0..4 grade colors.
  final Color Function(double value)? colorForValue;

  @override
  List<Object> paint(TrackPaintContext ctx, TrackInterval interval, Object? detail) {
    final canvas = ctx.canvas;
    final size = ctx.size;
    canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
    final data = detail is QualityDetailData ? detail : null;
    if (data == null || data.t.isEmpty || data.channelNames.isEmpty) return const [];

    final names = data.channelNames.where(data.channels.containsKey).toList(growable: false);
    if (names.isEmpty) return const [];
    final laneH = 1.0 / names.length;
    final textPainter = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
    final dt = data.t.length < 2 ? 1 / 32.0 : (data.t.last - data.t.first) / (data.t.length - 1);

    for (var i = 0; i < names.length; i++) {
      final name = names[i];
      final series = data.channels[name]!;
      final laneTop = 1.0 - i * laneH;
      final laneBottom = 1.0 - (i + 1) * laneH;
      final top = ctx.normYToCanvas(laneTop);
      final bot = ctx.normYToCanvas(laneBottom);
      for (var k = 0; k < data.t.length; k++) {
        final x0 = ctx.timeToX(data.t[k]);
        final x1 = ctx.timeToX(k + 1 < data.t.length ? data.t[k + 1] : data.t[k] + dt);
        canvas.drawRect(
          Rect.fromLTRB(x0, top, x1 < x0 + 1 ? x0 + 1 : x1, bot),
          Paint()..color = (colorForValue ?? qualityGradeColor)(series[k]),
        );
      }
      textPainter.text = TextSpan(
        text: name,
        style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 9),
      );
      textPainter.layout(maxWidth: labelGutterWidth - 2);
      final mid = (laneBottom + laneTop) / 2;
      textPainter.paint(canvas, Offset(2, ctx.normYToCanvas(mid) - textPainter.height / 2));
    }
    return const [];
  }
}

/// Convenience [CustomPainter] for a contact-quality heatmap.
class QualityTrackPainter extends CustomPainter {
  QualityTrackPainter({
    required this.controller,
    required this.interval,
    required this.detail,
  });

  final TimelineController controller;
  final TrackInterval interval;
  final QualityDetailData? detail;

  @override
  void paint(Canvas canvas, Size size) {
    QualityDetailRenderer().paint(
      TrackPaintContext(
        canvas: canvas,
        size: size,
        controller: controller,
        labelGutterWidth: 34,
        rightPad: 6,
      ),
      interval,
      detail,
    );
  }

  @override
  bool shouldRepaint(covariant QualityTrackPainter oldDelegate) {
    return oldDelegate.detail != detail ||
        oldDelegate.controller.tStart != controller.tStart ||
        oldDelegate.controller.tEnd != controller.tEnd;
  }
}
