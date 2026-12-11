import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_emotiv_logger/app/settings.dart';
import 'package:flutter_emotiv_logger/domain/samples.dart';
import 'package:flutter_emotiv_logger/plot/eeg_stacked_lane_plot.dart';
import 'package:flutter_emotiv_logger/plot/live_eeg_ring_buffer.dart';
import 'package:flutter_emotiv_logger/plot/plot_downsample.dart';
import 'package:flutter_emotiv_logger/plot/plot_isolation.dart';
import 'package:flutter_emotiv_logger/plot/plot_prep_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('finiteSegments1d', () {
    test('splits on NaN runs', () {
      final s = Float64List.fromList([1, 2, double.nan, double.nan, 3, 4]);
      expect(finiteSegments1d(s, s.length), [
        (start: 0, end: 2),
        (start: 4, end: 6),
      ]);
    });
  });

  group('lttbDownsampleGapAware', () {
    test('inserts NaN separators between finite runs', () {
      final s = Float64List(20);
      for (var i = 0; i < 20; i++) {
        s[i] = i.toDouble();
      }
      for (var i = 8; i < 12; i++) {
        s[i] = double.nan;
      }
      final ds = lttbDownsampleGapAware(s, 20, 12);
      expect(ds.any((v) => v.isNaN), isTrue);
      expect(ds.first, 0.0);
      expect(ds.last, 19.0);
    });
  });

  group('PlotPrepPipeline', () {
    test('prepareSnapshotSync masks poor CQ and records prep micros', () {
      PlotPaintBudget.reset();
      final data = Float64List.fromList([1, 2, 3, 4]);
      final grades = Uint8List.fromList([4, 1, 1, 4]);
      final job = PlotPrepJob(
        revision: 7,
        channelCount: 1,
        sampleCount: 4,
        channelMajorData: data,
        channelMajorGrades: grades,
        maxPoints: 4,
        maskPoorCq: true,
        gapAware: true,
        latestOverallCq: 50,
        latestChannelGrades: Uint8List.fromList([4]),
        cqHistoryTiers: Uint8List(0),
        cqHistoryChannelTiers: Uint8List(0),
        lagSamples: 0,
        historyLength: 4,
        viewWindowSamples: 4,
        lastWallClockMs: 1000,
      );
      final snap = PlotPrepPipeline.prepareSnapshotSync(job);
      expect(snap.revision, 7);
      expect(snap.downsampledChannels.single.any((v) => v.isNaN), isTrue);
      expect(snap.prepMicros, greaterThanOrEqualTo(0));
      expect(PlotPaintBudget.lastPrepMicros, snap.prepMicros);
    });
  });

  group('PlotPaintBudget', () {
    testWidgets(
      'EegStackedLanePlot records paint micros under fail threshold',
      (tester) async {
        PlotPaintBudget.reset();
        final ring = LiveEegRingBuffer();
        for (var i = 0; i < 200; i++) {
          ring.push(
            EegSample(
              values: List<double>.generate(
                EegSample.channelCount,
                (ch) => 40.0 * math.sin((i + ch * 5) * 0.12),
              ),
              receiveMonoUs: i * 7812,
              wallClock: DateTime.fromMillisecondsSinceEpoch(1000 + i * 8),
              contactQualityGrades: List<int>.filled(EegSample.channelCount, 4),
            ),
          );
        }
        final snap = ring.snapshot(maskPoorCq: false);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EegStackedLanePlot(snapshot: snap),
            ),
          ),
        );
        await tester.pump();

        expect(PlotPaintBudget.paintCount, greaterThan(0));
        expect(
          PlotPaintBudget.lastPaintMicros,
          lessThan(PlotPaintBudget.testFailThresholdMicros),
        );
        expect(PlotPaintBudget.lastPainterName, 'EegStackedLanePlot');
      },
    );
  });

  group('livePlotsEnabled', () {
    test('requires feature flag and settings', () {
      expect(
        livePlotsEnabled(settings: const AppSettings(livePlotsEnabled: true)),
        isTrue,
      );
      expect(
        livePlotsEnabled(settings: const AppSettings(livePlotsEnabled: false)),
        isFalse,
      );
    });
  });
}
