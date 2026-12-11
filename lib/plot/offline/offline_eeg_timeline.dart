import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../eeg_stacked_lane_plot.dart';
import '../live_eeg_ring_buffer.dart';
import '../plot_downsample.dart';
import '../plot_isolation.dart';
import 'offline_eeg_csv_loader.dart';

/// Offline Sessions EEG reviewer (overview LOD + detail viewport).
///
/// Acquisition-safe by construction: reads finished `eeg.csv` only, never
/// subscribes to SampleHub. Refuse to open while [SessionRecord.isActive].
class OfflineEegTimelinePage extends StatefulWidget {
  const OfflineEegTimelinePage({
    super.key,
    required this.sessionPath,
    required this.deviceName,
    this.isRecording = false,
  });

  final String sessionPath;
  final String deviceName;
  final bool isRecording;

  @override
  State<OfflineEegTimelinePage> createState() => _OfflineEegTimelinePageState();
}

class _OfflineEegTimelinePageState extends State<OfflineEegTimelinePage> {
  final _loader = OfflineEegCsvLoader();
  OfflineEegOverview? _overview;
  OfflineEegDetail? _detail;
  Object? _error;
  bool _loading = true;

  /// Visible detail window as fraction of the full recording `[0, 1]`.
  double _windowStartFrac = 0;
  double _windowWidthFrac = 0.05;

  @override
  void initState() {
    super.initState();
    if (!widget.isRecording) {
      _load();
    } else {
      _loading = false;
      _error = 'Session is still recording — offline review is disabled.';
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final csvPath = p.join(widget.sessionPath, 'eeg.csv');
      final overview = await _loader.loadFile(csvPath);
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _loading = false;
        if (overview.totalSamples > 0) {
          final ideal =
              (LiveEegRingBuffer.defaultViewWindowSamples / overview.totalSamples)
                  .clamp(0.01, 1.0);
          _windowWidthFrac = ideal.toDouble();
          _windowStartFrac = (1.0 - _windowWidthFrac).clamp(0.0, 1.0);
        }
        _refreshDetail();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  void _refreshDetail() {
    final overview = _overview;
    if (overview == null || overview.totalSamples == 0) {
      _detail = null;
      return;
    }
    final start = (_windowStartFrac * overview.totalSamples).floor();
    final end = math.min(
      overview.totalSamples,
      start + (_windowWidthFrac * overview.totalSamples).ceil(),
    );
    _detail = _loader.fetchDetail(startSample: start, endSample: end);
  }

  void _onOverviewPan(double dx, double width) {
    final overview = _overview;
    if (overview == null || width <= 0) return;
    final deltaFrac = dx / width;
    setState(() {
      _windowStartFrac =
          (_windowStartFrac - deltaFrac).clamp(0.0, 1.0 - _windowWidthFrac);
      _refreshDetail();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.deviceName),
            Text(
              p.basename(widget.sessionPath),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (widget.isRecording) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Offline EEG review is disabled while this session is recording.\n'
            'Acquisition and file writers must not share the UI plot path.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Failed to load eeg.csv:\n$_error', textAlign: TextAlign.center),
        ),
      );
    }
    final overview = _overview;
    final detail = _detail;
    if (overview == null || overview.totalSamples == 0) {
      return const Center(child: Text('No EEG samples in this session.'));
    }

    final snap = _detailToSnapshot(detail);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Offline review · ${overview.totalSamples} samples · '
          '${overview.durationSeconds.toStringAsFixed(1)} s',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Overview + detail LOD (CustomPainter). Does not use SampleHub.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.grey.shade600,
              ),
        ),
        const SizedBox(height: 12),
        Text('Overview', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        OfflineEegOverviewStrip(
          overview: overview,
          windowStartFrac: _windowStartFrac,
          windowWidthFrac: _windowWidthFrac,
          onPan: _onOverviewPan,
        ),
        const SizedBox(height: 16),
        Text(
          'Detail  '
          '${detail == null ? '' : '${detail.startSeconds.toStringAsFixed(2)}–'
              '${detail.endSeconds.toStringAsFixed(2)} s'}',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        EegStackedLanePlot(
          snapshot: snap,
          streaming: false,
          height: 220,
          scrubEnabled: false,
        ),
      ],
    );
  }

  LiveEegPlotSnapshot _detailToSnapshot(OfflineEegDetail? detail) {
    if (detail == null || detail.channels.isEmpty) {
      return LiveEegPlotSnapshot.empty;
    }
    return LiveEegPlotSnapshot(
      revision: detail.startSample + detail.endSample,
      channelCount: detail.channels.length,
      sampleCount: detail.sampleCount,
      downsampledChannels: detail.channels,
      latestOverallCq: 0,
      latestChannelGrades: Uint8List(detail.channels.length),
      cqHistoryTiers: Uint8List(0),
      cqHistoryChannelTiers: Uint8List(0),
      lagSamples: 0,
      historyLength: detail.sampleCount,
      viewWindowSamples: detail.sampleCount,
      lastWallClock: null,
    );
  }
}

/// Overview envelope strip with a draggable detail window highlight.
class OfflineEegOverviewStrip extends StatelessWidget {
  const OfflineEegOverviewStrip({
    super.key,
    required this.overview,
    required this.windowStartFrac,
    required this.windowWidthFrac,
    this.height = 56,
    this.onPan,
  });

  final OfflineEegOverview overview;
  final double windowStartFrac;
  final double windowWidthFrac;
  final double height;
  final void Function(double dx, double width)? onPan;

  @override
  Widget build(BuildContext context) {
    Widget child = RepaintBoundary(
      child: CustomPaint(
        painter: _OverviewPainter(
          overview: overview,
          windowStartFrac: windowStartFrac,
          windowWidthFrac: windowWidthFrac,
        ),
        child: SizedBox(height: height, width: double.infinity),
      ),
    );
    if (onPan != null) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) {
          final box = context.findRenderObject() as RenderBox?;
          final w = box?.size.width ?? 1.0;
          onPan!(d.delta.dx, w);
        },
        child: child,
      );
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: const Color(0xFF14181F),
          child: child,
        ),
      ),
    );
  }
}

class _OverviewPainter extends CustomPainter {
  _OverviewPainter({
    required this.overview,
    required this.windowStartFrac,
    required this.windowWidthFrac,
  });

  final OfflineEegOverview overview;
  final double windowStartFrac;
  final double windowWidthFrac;

  @override
  void paint(Canvas canvas, Size size) {
    final sw = Stopwatch()..start();
    if (overview.bucketCount == 0 || overview.channelCount == 0) {
      PlotPaintBudget.record('OfflineEegOverviewStrip', sw.elapsedMicroseconds);
      return;
    }

    // Mean envelope across channels for a single overview ribbon.
    final buckets = overview.bucketCount;
    final meanMin = Float64List(buckets);
    final meanMax = Float64List(buckets);
    for (var b = 0; b < buckets; b++) {
      var loSum = 0.0;
      var hiSum = 0.0;
      var count = 0;
      for (var ch = 0; ch < overview.channelCount; ch++) {
        final idx = ch * buckets + b;
        final lo = overview.minEnvelope[idx];
        final hi = overview.maxEnvelope[idx];
        if (!lo.isFinite || !hi.isFinite) continue;
        loSum += lo;
        hiSum += hi;
        count++;
      }
      if (count == 0) {
        meanMin[b] = double.nan;
        meanMax[b] = double.nan;
      } else {
        meanMin[b] = loSum / count;
        meanMax[b] = hiSum / count;
      }
    }

    var gMin = double.infinity;
    var gMax = double.negativeInfinity;
    for (var b = 0; b < buckets; b++) {
      final lo = meanMin[b];
      final hi = meanMax[b];
      if (lo.isFinite && lo < gMin) gMin = lo;
      if (hi.isFinite && hi > gMax) gMax = hi;
    }
    if (!gMin.isFinite || !gMax.isFinite) {
      PlotPaintBudget.record('OfflineEegOverviewStrip', sw.elapsedMicroseconds);
      return;
    }
    final span = (gMax - gMin).abs() < 1e-9 ? 1.0 : (gMax - gMin);

    final fill = Paint()
      ..color = const Color(0xFF64B5F6).withValues(alpha: 0.55)
      ..style = PaintingStyle.fill;
    final path = Path();
    final dx = size.width / math.max(1, buckets - 1);
    var started = false;
    for (final seg in finiteSegments1d(meanMax, buckets)) {
      for (var i = seg.start; i < seg.end; i++) {
        final x = i * dx;
        final y = size.height *
            (1.0 - ((meanMax[i] - gMin) / span).clamp(0.0, 1.0));
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
      }
    }
    for (var i = buckets - 1; i >= 0; i--) {
      final lo = meanMin[i];
      if (!lo.isFinite) continue;
      final x = i * dx;
      final y =
          size.height * (1.0 - ((lo - gMin) / span).clamp(0.0, 1.0));
      path.lineTo(x, y);
    }
    path.close();
    canvas.drawPath(path, fill);

    final winLeft = windowStartFrac * size.width;
    final winWidth = windowWidthFrac * size.width;
    final winPaint = Paint()
      ..color = const Color(0x66FFFFFF)
      ..style = PaintingStyle.fill;
    canvas.drawRect(Rect.fromLTWH(winLeft, 0, winWidth, size.height), winPaint);
    final edge = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(winLeft, 0), Offset(winLeft, size.height), edge);
    canvas.drawLine(
      Offset(winLeft + winWidth, 0),
      Offset(winLeft + winWidth, size.height),
      edge,
    );

    PlotPaintBudget.record('OfflineEegOverviewStrip', sw.elapsedMicroseconds);
  }

  @override
  bool shouldRepaint(covariant _OverviewPainter oldDelegate) {
    return oldDelegate.overview != overview ||
        oldDelegate.windowStartFrac != windowStartFrac ||
        oldDelegate.windowWidthFrac != windowWidthFrac;
  }
}
