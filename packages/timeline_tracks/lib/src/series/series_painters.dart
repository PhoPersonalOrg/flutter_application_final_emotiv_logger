import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/detail_renderer.dart';
import '../core/track_interval.dart';

/// One polyline. [t] and [y] are the same length.
class LineSeries {
  const LineSeries({required this.name, required this.t, required this.y, required this.color, this.strokeWidth = 1.2});

  final String name;
  final Float64List t;
  final Float64List y;
  final Color color;
  final double strokeWidth;
}

/// Unit-Y lines. [stacked] gives each series its own lane; otherwise they overlay.
/// [sharedScale] uses one min/max for every series.
class MultiSeriesLineDetailData {
  const MultiSeriesLineDetailData({
    required this.series,
    this.sharedScale = false,
    this.stacked = false,
    this.backgroundColor = const Color(0xFF101418),
  });

  final List<LineSeries> series;
  final bool sharedScale;
  final bool stacked;
  final Color backgroundColor;
}

class MultiSeriesLineDetailRenderer extends DetailRenderer {
  MultiSeriesLineDetailRenderer();

  @override
  List<Object> paint(TrackPaintContext ctx, TrackInterval interval, Object? detail) {
    final data = detail is MultiSeriesLineDetailData ? detail : null;
    ctx.canvas.drawRect(Offset.zero & ctx.size, Paint()..color = data?.backgroundColor ?? const Color(0xFF101418));
    if (data == null || data.series.isEmpty) return const [];
    final series = [for (final item in data.series) if (item.t.isNotEmpty && item.y.isNotEmpty) item];
    if (series.isEmpty) return const [];
    (double, double)? shared;
    if (data.sharedScale) {
      shared = _rangeOf([for (final item in series) item.y]);
    }
    final n = series.length;
    for (var i = 0; i < n; i++) {
      final item = series[i];
      final range = shared ?? _rangeOf([item.y]);
      final laneBottom = data.stacked ? 1.0 - (i + 1) / n : 0.0;
      final laneTop = data.stacked ? 1.0 - i / n : 1.0;
      _paintLine(ctx, item, range, laneBottom, laneTop);
      if (data.stacked) {
        _paintLabel(ctx, item.name, item.color, ctx.normYToCanvas((laneBottom + laneTop) / 2));
      }
    }
    return const [];
  }
}

class IntervalBand {
  const IntervalBand({required this.tStart, required this.tDuration, this.color = const Color(0xEB2A0707)});

  final double tStart;
  final double tDuration;
  final Color color;
}

class IntervalBandDetailData {
  const IntervalBandDetailData({required this.bands, this.backgroundColor = const Color(0x00000000)});

  final List<IntervalBand> bands;
  final Color backgroundColor;
}

class IntervalBandDetailRenderer extends DetailRenderer {
  IntervalBandDetailRenderer();

  @override
  List<Object> paint(TrackPaintContext ctx, TrackInterval interval, Object? detail) {
    final data = detail is IntervalBandDetailData ? detail : null;
    if (data == null) return const [];
    if (data.backgroundColor.alpha > 0) {
      ctx.canvas.drawRect(Offset.zero & ctx.size, Paint()..color = data.backgroundColor);
    }
    for (final band in data.bands) {
      if (band.tDuration <= 0) continue;
      final x0 = ctx.timeToX(band.tStart);
      final x1 = ctx.timeToX(band.tStart + band.tDuration);
      final left = math.min(x0, x1);
      final right = math.max(x0, x1);
      ctx.canvas.drawRect(
        Rect.fromLTRB(left, 0, math.max(right, left + 1), ctx.size.height),
        Paint()..color = band.color,
      );
    }
    return const [];
  }
}

class TextEventMark {
  const TextEventMark({required this.t, required this.text, this.color = const Color(0xFFFFFFFF)});

  final double t;
  final String text;
  final Color color;
}

class TextEventDetailData {
  const TextEventDetailData({required this.events, this.backgroundColor = const Color(0xFF101418)});

  final List<TextEventMark> events;
  final Color backgroundColor;
}

class TextEventDetailRenderer extends DetailRenderer {
  TextEventDetailRenderer();

  @override
  List<Object> paint(TrackPaintContext ctx, TrackInterval interval, Object? detail) {
    final data = detail is TextEventDetailData ? detail : null;
    ctx.canvas.drawRect(Offset.zero & ctx.size, Paint()..color = data?.backgroundColor ?? const Color(0xFF101418));
    if (data == null) return const [];
    for (final event in data.events) {
      if (event.text.isEmpty) continue;
      final x = ctx.timeToX(event.t);
      ctx.canvas.drawLine(Offset(x, 0), Offset(x, ctx.size.height), Paint()..color = event.color.withAlpha(178)..strokeWidth = 1);
      final painter = TextPainter(
        text: TextSpan(text: event.text, style: TextStyle(color: event.color, fontSize: 10)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: ctx.size.height - 4);
      ctx.canvas.save();
      ctx.canvas.translate(x + 2, ctx.size.height - 2);
      ctx.canvas.rotate(-math.pi / 2);
      painter.paint(ctx.canvas, Offset.zero);
      ctx.canvas.restore();
    }
    return const [];
  }
}

/// Mouse x/y in the lower band, speed (cyan) and jerk (pink) in the upper band.
class XyTrailDetailData {
  const XyTrailDetailData({required this.t, required this.x, required this.y, this.speed, this.jerk});

  final Float64List t;
  final Float64List x;
  final Float64List y;
  final Float64List? speed;
  final Float64List? jerk;
}

class XyTrailDetailRenderer extends DetailRenderer {
  XyTrailDetailRenderer();

  static const Color xColor = Color(0xFF8B4513);
  static const Color yColor = Color(0xFFD2A679);
  static const Color speedColor = Color(0xFF26C6DA);
  static const Color jerkColor = Color(0xFFF48FB1);

  @override
  List<Object> paint(TrackPaintContext ctx, TrackInterval interval, Object? detail) {
    ctx.canvas.drawRect(Offset.zero & ctx.size, Paint()..color = const Color(0xFF101418));
    final data = detail is XyTrailDetailData ? detail : null;
    if (data == null || data.t.isEmpty) return const [];
    const split = 0.72;
    final splitY = ctx.normYToCanvas(split);
    ctx.canvas.drawLine(Offset(ctx.plotLeft, splitY), Offset(ctx.plotLeft + ctx.plotWidth, splitY), Paint()..color = const Color(0xFF37474F));
    _paintMapped(ctx, data.t, data.x, xColor, 0, split);
    _paintMapped(ctx, data.t, data.y, yColor, 0, split);
    final speed = data.speed;
    final jerk = data.jerk;
    if (speed != null && speed.isNotEmpty) _paintMapped(ctx, data.t, speed, speedColor, split, 1);
    if (jerk != null && jerk.isNotEmpty) _paintMapped(ctx, data.t, jerk, jerkColor, split, 1);
    _paintLabel(ctx, 'x', xColor, ctx.normYToCanvas(split * 0.72));
    _paintLabel(ctx, 'y', yColor, ctx.normYToCanvas(split * 0.28));
    return const [];
  }
}

(double, double) _rangeOf(List<Float64List> columns) {
  var lo = double.infinity;
  var hi = double.negativeInfinity;
  for (final column in columns) {
    for (final value in column) {
      if (!value.isFinite) continue;
      if (value < lo) lo = value;
      if (value > hi) hi = value;
    }
  }
  if (lo == double.infinity) return (0.0, 1.0);
  if (hi <= lo) return (lo - 0.5, lo + 0.5);
  return (lo, hi);
}

void _paintLine(TrackPaintContext ctx, LineSeries series, (double, double) range, double laneBottom, double laneTop) {
  final n = math.min(series.t.length, series.y.length);
  if (n < 1) return;
  final span = range.$2 - range.$1;
  final path = Path();
  var started = false;
  for (var i = 0; i < n; i++) {
    final value = series.y[i];
    if (!value.isFinite) {
      started = false;
      continue;
    }
    final unit = span == 0 ? 0.5 : (value - range.$1) / span;
    final yNorm = laneBottom + unit.clamp(0.0, 1.0) * (laneTop - laneBottom);
    final point = Offset(ctx.timeToX(series.t[i]), ctx.normYToCanvas(yNorm));
    if (!started) {
      path.moveTo(point.dx, point.dy);
      started = true;
    } else {
      path.lineTo(point.dx, point.dy);
    }
  }
  ctx.canvas.drawPath(path, Paint()..color = series.color..style = PaintingStyle.stroke..strokeWidth = series.strokeWidth..isAntiAlias = true);
}

void _paintMapped(TrackPaintContext ctx, Float64List t, Float64List y, Color color, double laneBottom, double laneTop) {
  _paintLine(ctx, LineSeries(name: '', t: t, y: y, color: color), _rangeOf([y]), laneBottom, laneTop);
}

void _paintLabel(TrackPaintContext ctx, String text, Color color, double y) {
  if (text.isEmpty) return;
  final painter = TextPainter(
    text: TextSpan(text: text, style: TextStyle(color: color, fontSize: 10)),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout(maxWidth: ctx.plotLeft);
  painter.paint(ctx.canvas, Offset(2, y - painter.height / 2));
}
