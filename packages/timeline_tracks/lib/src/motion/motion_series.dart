import 'dart:typed_data';

/// Multi-channel motion/IMU time series on a shared Unix-seconds time base.
class MotionSeries {
  MotionSeries({
    required this.t,
    required Map<String, Float64List> channels,
  }) : channels = Map<String, Float64List>.unmodifiable(channels) {
    for (final entry in this.channels.entries) {
      if (entry.value.length != t.length) {
        throw ArgumentError(
          'Channel ${entry.key} length ${entry.value.length} != t.length ${t.length}',
        );
      }
    }
  }

  /// Sample times in Unix seconds (sorted ascending).
  final Float64List t;

  /// Named channel series (e.g. AccX, GyroZ, MagY).
  final Map<String, Float64List> channels;

  int get length => t.length;

  bool get isEmpty => t.isEmpty;

  (double, double) get timeRange {
    if (t.isEmpty) return (0.0, 1.0);
    return (t.first, t.last <= t.first ? t.first + 1e-6 : t.last);
  }

  /// Build from parallel lists (copies into typed arrays).
  factory MotionSeries.fromLists({
    required List<double> t,
    required Map<String, List<double>> channels,
  }) {
    final tt = Float64List.fromList(t);
    final ch = <String, Float64List>{};
    for (final e in channels.entries) {
      ch[e.key] = Float64List.fromList(e.value);
    }
    return MotionSeries(t: tt, channels: ch);
  }
}
