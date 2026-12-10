import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

void main() {
  testWidgets('SpectrogramTrackPainter paints STFT heatmap', (tester) async {
    const fs = 128.0;
    const n = 256;
    final samples = Float64List(n);
    for (var i = 0; i < n; i++) {
      samples[i] = math.sin(2 * math.pi * 12 * i / fs);
    }
    final result = computeSpectrogram(
      samples2d: [samples],
      chNames: const ['AF3'],
      fs: fs,
      tUnixStart: 0,
      nperseg: 64,
      noverlap: 32,
    )!;
    final controller = TimelineController(
      tStart: result.t.first - result.hopSeconds,
      tEnd: result.t.last + result.hopSeconds,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomPaint(
            painter: SpectrogramTrackPainter(
              controller: controller,
              interval: TrackInterval(
                tStart: controller.tStart,
                tDuration: controller.duration,
              ),
              detail: SpectrogramDetailData(result: result),
            ),
            child: const SizedBox(width: 320, height: 120),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CustomPaint), findsWidgets);
  });
}
