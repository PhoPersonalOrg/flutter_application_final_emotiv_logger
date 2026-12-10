import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/detail_renderer.dart';
import '../core/timeline_controller.dart';
import '../core/track_interval.dart';
import 'spectrogram_result.dart';
import 'spectrogram_track_config.dart';
import 'stft.dart';

/// Detail payload for [SpectrogramDetailRenderer].
class SpectrogramDetailData {
  const SpectrogramDetailData({required this.result});

  final SpectrogramResult result;
}

/// Heatmap SPECTROGRAM detail painter (dB, freq crop, channel average).
class SpectrogramDetailRenderer extends DetailRenderer {
  SpectrogramDetailRenderer({SpectrogramTrackConfig? config})
      : config = config ?? SpectrogramTrackConfig();

  final SpectrogramTrackConfig config;

  @override
  List<Object> paint(
    TrackPaintContext ctx,
    TrackInterval interval,
    Object? detail,
  ) {
    final canvas = ctx.canvas;
    final size = ctx.size;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = config.backgroundColor,
    );

    final data = detail is SpectrogramDetailData ? detail : null;
    final result = data?.result;
    if (result == null || result.timeCount == 0 || result.freqCount == 0) {
      return const [];
    }

    final avg = result.averageChannels(config.groupChannels);
    final db = powerGridToDb(avg);

    var f0 = 0;
    var f1 = result.freqCount - 1;
    for (var i = 0; i < result.freqs.length; i++) {
      if (result.freqs[i] < config.freqMin) f0 = i;
      if (result.freqs[i] <= config.freqMax) f1 = i;
    }
    if (f1 <= f0) {
      f0 = 0;
      f1 = result.freqCount - 1;
    }
    final fCount = f1 - f0 + 1;
    final tCount = result.timeCount;

    final vmin = config.dbLevels.$1;
    final vmax = config.dbLevels.$2;
    final vspan = (vmax - vmin).abs() < 1e-9 ? 1.0 : (vmax - vmin);

    final hop = result.hopSeconds;
    final half = hop / 2;
    for (var ti = 0; ti < tCount; ti++) {
      final tCenter = result.t[ti];
      final x0 = ctx.timeToX(tCenter - half);
      final x1 = ctx.timeToX(tCenter + half);
      final w = math.max(1.0, x1 - x0);
      for (var fi = 0; fi < fCount; fi++) {
        final srcF = f0 + fi;
        final v = ((db[srcF][ti] - vmin) / vspan).clamp(0.0, 1.0);
        final color = config.colormap[(v * 255).round().clamp(0, 255)];
        final yNorm0 = fi / fCount;
        final yNorm1 = (fi + 1) / fCount;
        final top = ctx.normYToCanvas(yNorm1);
        final bot = ctx.normYToCanvas(yNorm0);
        canvas.drawRect(
          Rect.fromLTRB(x0, top, x0 + w, bot),
          Paint()..color = color,
        );
      }
    }

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    void labelAt(double freq, String text) {
      final u = ((freq - config.freqMin) /
              (config.freqMax - config.freqMin).clamp(1e-9, 1e9))
          .clamp(0.0, 1.0);
      textPainter.text = TextSpan(
        text: text,
        style: const TextStyle(color: Color(0xAAFFFFFF), fontSize: 9),
      );
      textPainter.layout(maxWidth: config.labelGutterWidth - 2);
      textPainter.paint(
        canvas,
        Offset(2, ctx.normYToCanvas(u) - textPainter.height / 2),
      );
    }

    labelAt(config.freqMin, config.freqMin.round().toString());
    labelAt(config.freqMax, config.freqMax.round().toString());

    return const [];
  }
}

/// Convenience [CustomPainter] for spectrogram detail.
class SpectrogramTrackPainter extends CustomPainter {
  SpectrogramTrackPainter({
    required this.controller,
    required this.interval,
    required this.detail,
    SpectrogramTrackConfig? config,
  }) : config = config ?? SpectrogramTrackConfig();

  final TimelineController controller;
  final TrackInterval interval;
  final SpectrogramDetailData? detail;
  final SpectrogramTrackConfig config;

  @override
  void paint(Canvas canvas, Size size) {
    SpectrogramDetailRenderer(config: config).paint(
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
  bool shouldRepaint(covariant SpectrogramTrackPainter oldDelegate) {
    return oldDelegate.detail != detail ||
        oldDelegate.controller.tStart != controller.tStart ||
        oldDelegate.controller.tEnd != controller.tEnd ||
        oldDelegate.interval.tStart != interval.tStart;
  }
}
