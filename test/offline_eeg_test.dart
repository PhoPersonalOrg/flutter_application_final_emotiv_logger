import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_emotiv_logger/domain/samples.dart';
import 'package:flutter_emotiv_logger/plot/offline/offline_eeg_csv_loader.dart';
import 'package:flutter_emotiv_logger/plot/offline/offline_eeg_timeline.dart';
import 'package:flutter_emotiv_logger/plot/plot_isolation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OfflineEegCsvLoader', () {
    test('builds overview envelopes and detail windows from CSV lines', () {
      final header =
          'wall_ms,mono_us,counter,marker_hw,${EegSample.channelNames.join(',')}';
      final lines = <String>[header];
      for (var i = 0; i < 100; i++) {
        final ch = List<double>.generate(EegSample.channelCount, (c) => i + c * 0.1);
        lines.add('0,$i,$i,0,${ch.join(',')}');
      }

      final loader = OfflineEegCsvLoader(overviewBuckets: 10, detailMaxPoints: 32);
      final overview = loader.loadLines(lines);
      expect(overview.totalSamples, 100);
      expect(overview.bucketCount, 10);
      expect(overview.minEnvelope.length, EegSample.channelCount * 10);

      final detail = loader.fetchDetail(startSample: 20, endSample: 60);
      expect(detail.startSample, 20);
      expect(detail.endSample, 60);
      expect(detail.channels.length, EegSample.channelCount);
      expect(detail.channels.first.length, lessThanOrEqualTo(32));
    });

    test('loadFile reads eeg.csv from a temp session folder', () async {
      final dir = await Directory.systemTemp.createTemp('offline_eeg_');
      addTearDown(() => dir.delete(recursive: true));
      final csv = File('${dir.path}/eeg.csv');
      final header =
          'wall_ms,mono_us,counter,marker_hw,${EegSample.channelNames.join(',')}';
      final buf = StringBuffer('$header\n');
      for (var i = 0; i < 40; i++) {
        final ch = List<double>.filled(EegSample.channelCount, i.toDouble());
        buf.writeln('0,$i,$i,0,${ch.join(',')}');
      }
      await csv.writeAsString(buf.toString());

      final loader = OfflineEegCsvLoader(overviewBuckets: 8);
      final overview = await loader.loadFile(csv.path);
      expect(overview.totalSamples, 40);
      expect(loader.isLoaded, isTrue);
    });
  });

  group('OfflineEegTimelinePage', () {
    testWidgets('blocks review while recording without touching SampleHub',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: OfflineEegTimelinePage(
            sessionPath: '/tmp/session_fake',
            deviceName: 'EPOC-X',
            isRecording: true,
          ),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('disabled while this session is recording'),
        findsOneWidget,
      );
    });

    testWidgets('overview strip records paint budget', (tester) async {
      PlotPaintBudget.reset();
      final loader = OfflineEegCsvLoader(overviewBuckets: 16);
      final header =
          'wall_ms,mono_us,counter,marker_hw,${EegSample.channelNames.join(',')}';
      final lines = <String>[header];
      for (var i = 0; i < 64; i++) {
        final ch = List<double>.generate(
          EegSample.channelCount,
          (c) => (i + c).toDouble(),
        );
        lines.add('0,$i,$i,0,${ch.join(',')}');
      }
      final overview = loader.loadLines(lines);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineEegOverviewStrip(
              overview: overview,
              windowStartFrac: 0.2,
              windowWidthFrac: 0.1,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(PlotPaintBudget.lastPainterName, 'OfflineEegOverviewStrip');
      expect(
        PlotPaintBudget.lastPaintMicros,
        lessThan(PlotPaintBudget.testFailThresholdMicros),
      );
    });
  });
}
