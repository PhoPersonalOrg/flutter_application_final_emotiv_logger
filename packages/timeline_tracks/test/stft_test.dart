import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

void main() {
  group('computeSpectrogram', () {
    test('shape and hop match nperseg/noverlap', () {
      const fs = 128.0;
      const nperseg = 64;
      const noverlap = 32;
      const hop = nperseg - noverlap;
      const n = 512;
      final t0 = 1_700_000_000.0;

      final samples = Float64List(n);
      for (var i = 0; i < n; i++) {
        samples[i] = math.sin(2 * math.pi * 10 * i / fs);
      }

      final result = computeSpectrogram(
        samples2d: [samples, Float64List.fromList(samples)],
        chNames: const ['Ch1', 'Ch2'],
        fs: fs,
        tUnixStart: t0,
        nperseg: nperseg,
        noverlap: noverlap,
      );

      expect(result, isNotNull);
      expect(result!.hopSamples, hop);
      expect(result.npersegEff, nperseg);
      expect(result.noverlapEff, noverlap);
      expect(result.channelCount, 2);
      expect(result.freqCount, nperseg ~/ 2 + 1);
      expect(result.timeCount, greaterThan(1));
      expect(result.freqs.first, closeTo(0, 1e-9));
      expect(result.freqs.last, closeTo(fs / 2, 1e-6));
      expect(result.t.first, greaterThanOrEqualTo(t0 - 1e-6));
    });

    test('liveMode halves default nperseg/noverlap', () {
      const fs = 128.0;
      final n = 600;
      final samples = Float64List(n);
      for (var i = 0; i < n; i++) {
        samples[i] = i.toDouble();
      }
      final result = computeSpectrogram(
        samples2d: [samples],
        chNames: const ['AF3'],
        fs: fs,
        tUnixStart: 0,
        liveMode: true,
      );
      expect(result, isNotNull);
      expect(result!.npersegEff, kLiveSpectrogramNperseg);
      expect(result.noverlapEff, kLiveSpectrogramNoverlap);
      expect(result.hopSamples, kLiveSpectrogramNperseg - kLiveSpectrogramNoverlap);
    });

    test('powerToDb and channel average', () {
      const fs = 64.0;
      final n = 256;
      final a = Float64List(n);
      final b = Float64List(n);
      for (var i = 0; i < n; i++) {
        a[i] = 1.0;
        b[i] = 3.0;
      }
      final result = computeSpectrogram(
        samples2d: [a, b],
        chNames: const ['A', 'B'],
        fs: fs,
        tUnixStart: 0,
        nperseg: 64,
        noverlap: 32,
      )!;
      final avg = result.averageChannels(const ['A', 'B']);
      expect(avg.length, result.freqCount);
      expect(avg.first.length, result.timeCount);
      final db = powerToDb(Float64List.fromList([1.0, 100.0]));
      expect(db[0], closeTo(0.0, 1e-6));
      expect(db[1], closeTo(20.0, 1e-6));
    });
  });
}
