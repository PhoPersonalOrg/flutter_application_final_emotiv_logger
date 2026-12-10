import 'dart:math' as math;
import 'dart:typed_data';

/// Normalization modes matching pyPhoTimeline `ChannelNormalizationMode`.
enum ChannelNormalizationMode {
  /// Each channel uses its own min/max.
  individual,

  /// Channels in a group share one min/max range.
  groupMinMaxRange,

  /// Leave values as-is (caller maps into lane).
  none,
}

/// Default MOTION grouping from pyPhoTimeline:
/// Acc XYZ share a range; Gyro XYZ share; Mag XYZ share; quaternions share.
const List<List<String>> kDefaultMotionNormalizationGroups = [
  ['AccX', 'AccY', 'AccZ'],
  ['GyroX', 'GyroY', 'GyroZ'],
  ['MagX', 'MagY', 'MagZ'],
  ['Q0', 'Q1', 'Q2', 'Q3'],
];

/// Per-channel `(min, max)` ranges after applying [mode] / [groups].
Map<String, (double, double)> computeChannelRanges({
  required Map<String, Float64List> channels,
  required List<String> paintOrder,
  ChannelNormalizationMode mode = ChannelNormalizationMode.groupMinMaxRange,
  List<List<String>> groups = kDefaultMotionNormalizationGroups,
}) {
  final available = paintOrder
      .where(channels.containsKey)
      .toList(growable: false);
  final out = <String, (double, double)>{};

  if (mode == ChannelNormalizationMode.none) {
    for (final name in available) {
      out[name] = (-1.0, 1.0);
    }
    return out;
  }

  if (mode == ChannelNormalizationMode.individual) {
    for (final name in available) {
      out[name] = _minmax(channels[name]!);
    }
    return out;
  }

  // GROUPMINMAXRANGE
  final assigned = <String>{};
  for (final group in groups) {
    final present =
        group.where((n) => available.contains(n)).toList(growable: false);
    if (present.isEmpty) continue;
    var lo = double.infinity;
    var hi = -double.infinity;
    for (final name in present) {
      final mm = _minmax(channels[name]!);
      lo = math.min(lo, mm.$1);
      hi = math.max(hi, mm.$2);
      assigned.add(name);
    }
    if (hi <= lo) {
      hi = lo + 1e-9;
    }
    for (final name in present) {
      out[name] = (lo, hi);
    }
  }
  for (final name in available) {
    if (!assigned.contains(name)) {
      out[name] = _minmax(channels[name]!);
    }
  }
  return out;
}

(double, double) _minmax(Float64List xs) {
  if (xs.isEmpty) return (0.0, 1.0);
  var lo = xs[0];
  var hi = xs[0];
  for (var i = 1; i < xs.length; i++) {
    final v = xs[i];
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  if (hi <= lo) hi = lo + 1e-9;
  return (lo, hi);
}

/// Map [value] into lane-local `[0,1]` using [range].
double normalizeToUnit(double value, (double, double) range) {
  final span = range.$2 - range.$1;
  if (span <= 0) return 0.5;
  return ((value - range.$1) / span).clamp(0.0, 1.0);
}
