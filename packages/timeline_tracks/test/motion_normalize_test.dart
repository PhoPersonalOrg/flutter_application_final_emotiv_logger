import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

void main() {
  group('computeChannelRanges', () {
    test('Acc group shares min/max; Mag is separate', () {
      final channels = <String, Float64List>{
        'AccX': Float64List.fromList([0, 1, 2]),
        'AccY': Float64List.fromList([-1, 0, 1]),
        'AccZ': Float64List.fromList([0, 0, 0]),
        'MagX': Float64List.fromList([10, 20, 30]),
        'MagY': Float64List.fromList([11, 12, 13]),
        'MagZ': Float64List.fromList([14, 15, 16]),
      };

      final ranges = computeChannelRanges(
        channels: channels,
        paintOrder: channels.keys.toList(),
      );

      expect(ranges['AccX'], ( -1.0, 2.0 ));
      expect(ranges['AccY'], ( -1.0, 2.0 ));
      expect(ranges['AccZ'], ( -1.0, 2.0 ));
      expect(ranges['MagX']!.$1, 10.0);
      expect(ranges['MagX']!.$2, 30.0);
      expect(ranges['MagY'], ranges['MagX']);
      expect(ranges['MagZ'], ranges['MagX']);
    });

    test('partial Acc-only channels resolve without Gyro', () {
      final channels = <String, Float64List>{
        'AccX': Float64List.fromList([0, 1]),
        'AccY': Float64List.fromList([2, 3]),
        'AccZ': Float64List.fromList([4, 5]),
      };
      final ranges = computeChannelRanges(
        channels: channels,
        paintOrder: const [
          'AccX',
          'AccY',
          'AccZ',
          'GyroX',
          'GyroY',
          'GyroZ',
        ],
      );
      expect(ranges.keys.toSet(), {'AccX', 'AccY', 'AccZ'});
      expect(ranges['AccX'], (0.0, 5.0));
    });

    test('normalizeToUnit maps endpoints', () {
      expect(normalizeToUnit(0, (0, 10)), 0.0);
      expect(normalizeToUnit(10, (0, 10)), 1.0);
      expect(normalizeToUnit(5, (0, 10)), 0.5);
    });
  });

  group('MotionTrackDatasource', () {
    test('buildDetail intersects preferred channels and downsamples', () {
      final n = 200;
      final t = Float64List(n);
      final accX = Float64List(n);
      for (var i = 0; i < n; i++) {
        t[i] = 1000.0 + i / 32.0; // 32 Hz
        accX[i] = i.toDouble();
      }
      final series = MotionSeries(
        t: t,
        channels: {
          'AccX': accX,
          'AccY': Float64List(n),
          'AccZ': Float64List(n),
          'MagX': Float64List(n),
        },
      );
      final ds = MotionTrackDatasource(
        series: series,
        config: const MotionTrackConfig(maxPointsPerSecond: 10),
      );
      final detail = ds.buildDetail(t.first, t.last);
      expect(detail, isNotNull);
      expect(detail!.channelNames, containsAll(['AccX', 'AccY', 'AccZ']));
      expect(detail.channelNames, isNot(contains('GyroX')));
      expect(detail.t.length, lessThan(n));
      expect(detail.t.length, greaterThan(10));
    });
  });
}
