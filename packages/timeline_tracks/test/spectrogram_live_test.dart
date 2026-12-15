import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

void main() {
  test('live window scales with sample rate', () {
    expect(liveSpectrogramWindow(128), (512, 256));
    expect(liveSpectrogramWindow(256), (1024, 512));
    expect(liveSpectrogramWindow(64), (512, 256));
  });

  test('cache key holds until a new hop column exists', () {
    const fs = 128.0;
    final first = LiveSpectrogramPlan.plan(
      ringEarliest: 1_000,
      ringLatest: 1_010,
      fs: fs,
      gridOrigin: 1_000,
      channelNames: const ['AF3', 'F7'],
    )!;
    final still = LiveSpectrogramPlan.plan(
      ringEarliest: 1_000,
      ringLatest: 1_010.5,
      fs: fs,
      gridOrigin: first.gridOrigin,
      channelNames: const ['AF3', 'F7'],
    )!;
    expect(still.cacheKey, first.cacheKey);
    expect(still.nperseg, 512);
    expect(still.noverlap, 256);

    final hopSec = first.hopSamples / fs;
    final later = LiveSpectrogramPlan.plan(
      ringEarliest: 1_000,
      ringLatest: 1_010 + hopSec + 0.01,
      fs: fs,
      gridOrigin: first.gridOrigin,
      channelNames: const ['AF3', 'F7'],
    )!;
    expect(later.nColsEst, greaterThan(first.nColsEst));
    expect(later.cacheKey, isNot(first.cacheKey));
  });

  test('edge pad repeats the first sample and covers one window', () {
    final channel = Float64List.fromList([4, 5, 6, 7]);
    final padded = padLiveSpectrogramSeries(
      channels: [channel],
      firstSampleTime: 1.25,
      gridStart: 1.0,
      fs: 8,
      nperseg: 8,
    );
    expect(padded.channels.single.length, greaterThanOrEqualTo(8));
    expect(padded.channels.single.first, 4);
    expect(padded.channels.single.sublist(padded.channels.single.length - 4), [4, 5, 6, 7]);
  });
}
