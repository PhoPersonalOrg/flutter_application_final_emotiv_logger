import 'dart:math' as math;
import 'dart:typed_data';

/// Uniform stride downsample targeting roughly [maxPointsPerSecond] over the
/// `[t.first, t.last]` span. Returns the kept indices.
List<int> downsampleIndicesForRate({
  required Float64List t,
  required double maxPointsPerSecond,
}) {
  final n = t.length;
  if (n <= 2 || maxPointsPerSecond <= 0) {
    return List<int>.generate(n, (i) => i, growable: false);
  }
  final span = (t[n - 1] - t[0]).abs();
  if (span <= 0) {
    return List<int>.generate(n, (i) => i, growable: false);
  }
  final target = math.max(2, (span * maxPointsPerSecond).ceil());
  if (target >= n) {
    return List<int>.generate(n, (i) => i, growable: false);
  }
  final out = <int>[];
  for (var i = 0; i < target; i++) {
    final idx = ((i * (n - 1)) / (target - 1)).round();
    if (out.isEmpty || out.last != idx) out.add(idx);
  }
  if (out.last != n - 1) out.add(n - 1);
  return out;
}

/// Slice `[tStart, tEnd]` (inclusive with tiny epsilon) from a sorted time base.
(int, int) sliceIndexRange(Float64List t, double tStart, double tEnd) {
  if (t.isEmpty) return (0, 0);
  var lo = 0;
  var hi = t.length;
  // first index with t[i] >= tStart
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (t[mid] < tStart) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  final start = lo;
  lo = start;
  hi = t.length;
  final endExclusive = tEnd + 1e-3;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (t[mid] <= endExclusive) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return (start, lo);
}

Float64List gather(Float64List src, List<int> indices) {
  final out = Float64List(indices.length);
  for (var i = 0; i < indices.length; i++) {
    out[i] = src[indices[i]];
  }
  return out;
}
