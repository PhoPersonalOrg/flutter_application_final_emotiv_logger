import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

void main() {
  testWidgets('EEG and quality painters paint a viewport', (tester) async {
    const n = 32;
    final t = Float64List(n);
    final af3 = Float64List(n);
    final q = Float64List(n);
    for (var i = 0; i < n; i++) {
      t[i] = i / 32.0;
      af3[i] = i.toDouble();
      q[i] = (i % 5).toDouble();
    }
    final eeg = EegTrackDatasource(
      series: EegSeries(t: t, channels: {'AF3': af3}),
      id: 'EEG_test',
    );
    final quality = QualityTrackDatasource(
      series: QualitySeries(t: t, channels: {'AF3': q}),
      id: 'EEGQ_test',
    );
    final controller = TimelineController(tStart: t.first, tEnd: t.last, showNowLine: true, followLive: true);
    controller.dataStart = t.first;
    controller.dataEnd = t.last;
    controller.panByFraction(0.1);
    expect(controller.followLive, isFalse);
    controller.enableFollow(windowSeconds: 1);
    expect(controller.followLive, isTrue);

    final eegDetail = eeg.buildDetail(t.first, t.last);
    final qualityDetail = quality.buildDetail(t.first, t.last);
    expect(eegDetail, isNotNull);
    expect(qualityDetail!.channelNames, ['AF3']);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 80,
                width: 200,
                child: CustomPaint(
                  painter: EegTrackPainter(controller: controller, interval: TrackInterval(tStart: t.first, tDuration: t.last - t.first), detail: eegDetail),
                ),
              ),
              SizedBox(
                height: 40,
                width: 200,
                child: CustomPaint(
                  painter: QualityTrackPainter(controller: controller, interval: TrackInterval(tStart: t.first, tDuration: t.last - t.first), detail: qualityDetail),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(CustomPaint), findsWidgets);
  });
}
