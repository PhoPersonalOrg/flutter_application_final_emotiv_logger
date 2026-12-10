import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../domain/samples.dart';
import 'live_eeg_ring_buffer.dart';
import 'plot_downsample.dart';
import 'plot_isolation.dart';

/// 14-channel stacked raw EEG strip modeled after pyPhoTimeline's
/// `EEGPlotDetailRenderer` (`ChannelNormalizationMode.INDIVIDUAL`).
///
/// Uses a pure `CustomPainter` over pre-downsampled `Float64List` series — no
/// third-party chart widgets — so 20 Hz repaints stay sub-millisecond.
///
/// Optional [onPanPixels] enables horizontal scrub: drag right to inspect
/// older buffered samples (caller unfollows live and applies lag).
class EegStackedLanePlot extends StatelessWidget {
  const EegStackedLanePlot({
    super.key,
    required this.snapshot,
    this.streaming = true,
    this.channelNames = EegSample.channelNames,
    this.height = 196,
    this.onPanPixels,
    this.scrubEnabled = false,
  });

  final LiveEegPlotSnapshot snapshot;
  final bool streaming;
  final List<String> channelNames;
  final double height;

  /// Called with horizontal drag delta and the plot drawable width (excluding
  /// the channel-label gutter). Positive [dx] = finger moved right.
  final void Function(double dx, double plotWidth)? onPanPixels;

  /// When true, horizontal drag gestures are armed for scrubbing.
  final bool scrubEnabled;

  /// High-contrast 14-channel spectral palette inspired by pyPhoTimeline's
  /// `nipy_spectral` channel colors, tuned for dark EEG plot backgrounds.
  static const List<Color> channelPalette = [
    Color(0xFF9C6ADE), // AF3
    Color(0xFF64B5F6), // F7
    Color(0xFF4FC3F7), // F3
    Color(0xFF26C6DA), // FC5
    Color(0xFF26A69A), // T7
    Color(0xFF66BB6A), // P7
    Color(0xFF9CCC65), // O1
    Color(0xFFD4E157), // O2
    Color(0xFFFFEE58), // P8
    Color(0xFFFFCA28), // T8
    Color(0xFFFFA726), // FC6
    Color(0xFFFF7043), // F4
    Color(0xFFEF5350), // F8
    Color(0xFFEC407A), // AF4
  ];

  static const double labelGutterWidth = 34.0;
  static const double rightPad = 6.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final plotWidth =
            (width - labelGutterWidth - rightPad).clamp(1.0, width);

        Widget body = RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _EegStackedLanePainter(
                  snapshot: snapshot,
                  channelNames: channelNames,
                ),
              ),
              if (!snapshot.hasSamples)
                Center(
                  child: Text(
                    streaming
                        ? 'Waiting for EEG packets…'
                        : 'Idle — connect headset to stream raw EEG',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white70,
                        ),
                  ),
                ),
              if (snapshot.isScrubbing)
                const Positioned(
                  right: 8,
                  top: 6,
                  child: _ScrubbingBadge(),
                ),
            ],
          ),
        );

        if (scrubEnabled && onPanPixels != null) {
          body = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (details) {
              onPanPixels!(details.delta.dx, plotWidth);
            },
            child: body,
          );
        }

        return SizedBox(
          height: height,
          width: width,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ColoredBox(
              color: const Color(0xFF14181F),
              child: body,
            ),
          ),
        );
      },
    );
  }
}

class _ScrubbingBadge extends StatelessWidget {
  const _ScrubbingBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Text(
        'Paused',
        style: TextStyle(
          color: Colors.white70,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _EegStackedLanePainter extends CustomPainter {
  _EegStackedLanePainter({
    required this.snapshot,
    required this.channelNames,
  });

  final LiveEegPlotSnapshot snapshot;
  final List<String> channelNames;

  static const double _verticalPad = 4.0;
  static const double _laneInnerMarginFrac = 0.12;
  static const double _axisLabelHeight = 14.0;
  static const double _minorTickSeconds = 5.0;
  static const double _majorTickSeconds = 10.0;

  @override
  void paint(Canvas canvas, Size size) {
    final sw = Stopwatch()..start();
    final laneCount = channelNames.length;
    if (laneCount == 0 ||
        size.width <=
            EegStackedLanePlot.labelGutterWidth + EegStackedLanePlot.rightPad) {
      PlotPaintBudget.record('EegStackedLanePlot', sw.elapsedMicroseconds);
      return;
    }

    final scrubbing = snapshot.isScrubbing && snapshot.sampleCount > 0;
    final axisReserve = scrubbing ? _axisLabelHeight : 0.0;
    final usableHeight =
        (size.height - 2 * _verticalPad - axisReserve).clamp(1.0, size.height);
    final laneHeight = usableHeight / laneCount;
    final plotLeft = EegStackedLanePlot.labelGutterWidth;
    final plotRight = size.width - EegStackedLanePlot.rightPad;
    final plotWidth = plotRight - plotLeft;
    final plotTop = _verticalPad;
    final plotBottom = _verticalPad + usableHeight;

    // Subtle gutter separator + horizontal lane guides.
    final gridPaint = Paint()
      ..color = const Color(0x1FFFFFFF)
      ..strokeWidth = 0.5;
    canvas.drawLine(
      Offset(plotLeft, 0),
      Offset(plotLeft, size.height),
      gridPaint,
    );

    if (scrubbing) {
      _drawTimeGrid(
        canvas: canvas,
        plotLeft: plotLeft,
        plotWidth: plotWidth,
        plotTop: plotTop,
        plotBottom: plotBottom,
      );
    }

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );

    final fontSize = (laneHeight * 0.68).clamp(7.5, 10.0);

    for (var ch = 0; ch < laneCount; ch++) {
      final laneTop = _verticalPad + ch * laneHeight;
      final laneCenterY = laneTop + laneHeight * 0.5;

      if (ch > 0) {
        canvas.drawLine(
          Offset(plotLeft, laneTop),
          Offset(plotRight, laneTop),
          gridPaint,
        );
      }

      final color = EegStackedLanePlot
          .channelPalette[ch % EegStackedLanePlot.channelPalette.length];

      textPainter.text = TextSpan(
        text: channelNames[ch],
        style: TextStyle(
          color: color.withValues(alpha: 0.92),
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          height: 1.0,
        ),
      );
      textPainter.layout(maxWidth: EegStackedLanePlot.labelGutterWidth - 4);
          textPainter.paint(
        canvas,
        Offset(
          EegStackedLanePlot.labelGutterWidth - textPainter.width - 4,
          laneCenterY - textPainter.height * 0.5,
        ),
      );

      if (!snapshot.hasSamples || ch >= snapshot.downsampledChannels.length) {
        continue;
      }

      final series = snapshot.downsampledChannels[ch];
      _drawNormalizedSeries(
        canvas: canvas,
        series: series,
        left: plotLeft,
        width: plotWidth,
        laneTop: laneTop,
        laneHeight: laneHeight,
        color: color,
      );
    }
    PlotPaintBudget.record('EegStackedLanePlot', sw.elapsedMicroseconds);
  }

  /// Vertical bars at absolute times relative to now (`t = 0` at newest).
  void _drawTimeGrid({
    required Canvas canvas,
    required double plotLeft,
    required double plotWidth,
    required double plotTop,
    required double plotBottom,
  }) {
    final fs = EegSample.nominalRateHz;
    final lag = snapshot.lagSamples;
    final n = snapshot.sampleCount;
    final tStart = -(lag + n) / fs;
    final tEnd = -lag / fs;
    final duration = tEnd - tStart;
    if (duration <= 1e-9 || plotWidth <= 0) return;

    final minorPaint = Paint()
      ..color = const Color(0x28FFFFFF)
      ..strokeWidth = 0.7;
    final majorPaint = Paint()
      ..color = const Color(0x55FFFFFF)
      ..strokeWidth = 1.15;

    final labelPainter = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );

    // First minor tick at or after tStart on the 5 s lattice.
    var t = (tStart / _minorTickSeconds).ceil() * _minorTickSeconds;
    // Avoid skipping a tick that lands exactly on tStart due to float noise.
    if (t > tStart + 1e-9 && t - _minorTickSeconds >= tStart - 1e-9) {
      t -= _minorTickSeconds;
    }

    for (; t <= tEnd + 1e-9; t += _minorTickSeconds) {
      if (t < tStart - 1e-9) continue;
      final x = plotLeft + plotWidth * ((t - tStart) / duration);
      final stepIndex = (t / _minorTickSeconds).round();
      final isMajor = stepIndex %
              (_majorTickSeconds / _minorTickSeconds).round() ==
          0;

      canvas.drawLine(
        Offset(x, plotTop),
        Offset(x, plotBottom),
        isMajor ? majorPaint : minorPaint,
      );

      if (!isMajor) continue;

      final secs = (-t).round();
      final label = secs <= 0 ? '0s' : '-${secs}s';
      labelPainter.text = TextSpan(
        text: label,
        style: const TextStyle(
          color: Color(0x99FFFFFF),
          fontSize: 9,
          fontWeight: FontWeight.w500,
          height: 1.0,
        ),
      );
      labelPainter.layout();
      final labelX =
          (x - labelPainter.width * 0.5).clamp(plotLeft, plotLeft + plotWidth);
      labelPainter.paint(canvas, Offset(labelX, plotBottom + 1));
    }
  }

  void _drawNormalizedSeries({
    required Canvas canvas,
    required Float64List series,
    required double left,
    required double width,
    required double laneTop,
    required double laneHeight,
    required Color color,
  }) {
    final n = series.length;
    if (n == 0) return;

    var vMin = double.infinity;
    var vMax = double.negativeInfinity;
    for (var i = 0; i < n; i++) {
      final v = series[i];
      if (!v.isFinite) continue;
      if (v < vMin) vMin = v;
      if (v > vMax) vMax = v;
    }

    if (!vMin.isFinite || !vMax.isFinite) return;

    final span = vMax - vMin;
    final innerTop = laneTop + laneHeight * _laneInnerMarginFrac;
    final innerHeight = laneHeight * (1.0 - 2.0 * _laneInnerMarginFrac);

    final wavePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    if (n == 1) {
      final y = innerTop + innerHeight * 0.5;
      canvas.drawLine(Offset(left, y), Offset(left + width, y), wavePaint);
      return;
    }

    final dx = width / (n - 1);
    // pyPhoTimeline parity: one Path per finite segment so CQ gaps stay broken.
    for (final seg in finiteSegments1d(series, n)) {
      final segLen = seg.end - seg.start;
      if (segLen == 1) {
        final v = series[seg.start];
        final norm = span <= 1e-9 ? 0.5 : ((v - vMin) / span).clamp(0.0, 1.0);
        final x = left + seg.start * dx;
        final y = innerTop + innerHeight * (1.0 - norm);
        canvas.drawCircle(Offset(x, y), 1.1, wavePaint);
        continue;
      }
      final path = Path();
      for (var i = seg.start; i < seg.end; i++) {
        final v = series[i];
        final norm = span <= 1e-9 ? 0.5 : ((v - vMin) / span).clamp(0.0, 1.0);
        final x = left + i * dx;
        final y = innerTop + innerHeight * (1.0 - norm);
        if (i == seg.start) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, wavePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EegStackedLanePainter oldDelegate) {
    return oldDelegate.snapshot.revision != snapshot.revision ||
        oldDelegate.snapshot.lagSamples != snapshot.lagSamples ||
        oldDelegate.snapshot.sampleCount != snapshot.sampleCount ||
        oldDelegate.channelNames != channelNames;
  }
}
