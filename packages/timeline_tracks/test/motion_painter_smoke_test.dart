import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

void main() {
  testWidgets('MotionTrackPainter paints Acc-only detail', (tester) async {
    final n = 64;
    final t = Float64List(n);
    final accX = Float64List(n);
    final accY = Float64List(n);
    final accZ = Float64List(n);
    for (var i = 0; i < n; i++) {
      t[i] = i / 32.0;
      accX[i] = mathSin(i);
      accY[i] = 0.5;
      accZ[i] = -0.25;
    }
    final series = MotionSeries(
      t: t,
      channels: {'AccX': accX, 'AccY': accY, 'AccZ': accZ},
    );
    final ds = MotionTrackDatasource(series: series, id: 'MOTION_test');
    final detail = ds.buildDetail(t.first, t.last);
    final controller = TimelineController(tStart: t.first, tEnd: t.last);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomPaint(
            painter: MotionTrackPainter(
              controller: controller,
              interval: TrackInterval(
                tStart: t.first,
                tDuration: t.last - t.first,
              ),
              detail: detail,
            ),
            child: const SizedBox(width: 320, height: 140),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('TimelineView hosts a motion track', (tester) async {
    final series = MotionSeries.fromLists(
      t: [0, 1, 2, 3],
      channels: {
        'AccX': [0, 1, 0, -1],
        'AccY': [0, 0, 0, 0],
        'AccZ': [1, 1, 1, 1],
      },
    );
    final host = TimelineTrackHost();
    host.addTrack(
      MotionTrackDatasource(series: series),
      height: 100,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: TimelineView(host: host),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MOTION'), findsOneWidget);
  });
}

double mathSin(int i) => (i % 10) / 10.0;
