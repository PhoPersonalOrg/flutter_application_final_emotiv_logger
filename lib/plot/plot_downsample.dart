import 'dart:typed_data';

/// Half-open index range `[start, end)` of finite samples.
typedef FiniteSegment = ({int start, int end});

/// Cortex CQ grades at or below this value are treated as contact gaps (NaN).
///
/// Matches pyPhoTimeline quality masking for unknown/poor electrodes
/// (`0` none, `1` poor). Fair (`2`) and above stay drawable.
const int kCqMaskMaxGrade = 1;

/// Returns half-open `[start, end)` spans where [series] is finite.
List<FiniteSegment> finiteSegments1d(Float64List series, int length) {
  final n = length < series.length ? length : series.length;
  if (n <= 0) return const [];

  final out = <FiniteSegment>[];
  var i = 0;
  while (i < n) {
    while (i < n && !series[i].isFinite) {
      i++;
    }
    if (i >= n) break;
    final start = i;
    while (i < n && series[i].isFinite) {
      i++;
    }
    out.add((start: start, end: i));
  }
  return out;
}

/// Replace samples whose CQ grade is ≤ [kCqMaskMaxGrade] with NaN (in place).
void maskSeriesByCqGrades(
  Float64List series,
  Uint8List grades,
  int length, {
  int maxMaskGrade = kCqMaskMaxGrade,
}) {
  final n = length < series.length ? length : series.length;
  final gLen = grades.length;
  for (var i = 0; i < n; i++) {
    final g = i < gLen ? grades[i] : 0;
    if (g <= maxMaskGrade) {
      series[i] = double.nan;
    }
  }
}

/// Classic LTTB for a uniform-x series (ignores non-finite bucket candidates).
Float64List lttbDownsampleUniform(
  Float64List series,
  int length,
  int maxPoints,
) {
  if (length <= 0) return Float64List(0);
  final effectiveMax = maxPoints < 3 ? (length < 3 ? length : 3) : maxPoints;
  if (length <= effectiveMax) {
    final copy = Float64List(length);
    for (var i = 0; i < length; i++) {
      copy[i] = series[i];
    }
    return copy;
  }

  final out = Float64List(effectiveMax);
  out[0] = series[0];
  out[effectiveMax - 1] = series[length - 1];

  final bucketSize = (length - 2) / (effectiveMax - 2);
  var prevIdx = 0;

  for (var i = 1; i < effectiveMax - 1; i++) {
    final rangeStart = ((i - 1) * bucketSize).floor() + 1;
    var rangeEnd = (i * bucketSize).floor() + 1;
    if (rangeEnd > length - 1) rangeEnd = length - 1;

    final nextStart = (i * bucketSize).floor() + 1;
    var nextEnd = ((i + 1) * bucketSize).floor() + 1;
    if (nextEnd > length - 1) nextEnd = length - 1;

    late final double nextAvgX;
    late final double nextAvgY;
    if (nextStart < nextEnd) {
      nextAvgX = (nextStart + nextEnd - 1) * 0.5;
      var sumY = 0.0;
      var finiteCount = 0;
      for (var k = nextStart; k < nextEnd; k++) {
        final y = series[k];
        if (!y.isFinite) continue;
        sumY += y;
        finiteCount++;
      }
      nextAvgY = finiteCount > 0 ? sumY / finiteCount : series[length - 1];
    } else {
      nextAvgX = (length - 1).toDouble();
      nextAvgY = series[length - 1];
    }

    final prevX = prevIdx.toDouble();
    final prevY = series[prevIdx];
    final dxNext = nextAvgX - prevX;
    final dyNext = nextAvgY - prevY;

    var maxArea = -1.0;
    var bestIdx = rangeStart;
    for (var idx = rangeStart; idx < rangeEnd; idx++) {
      final y = series[idx];
      if (!y.isFinite) continue;
      final area = ((idx - prevX) * dyNext - dxNext * (y - prevY)).abs();
      if (area > maxArea) {
        maxArea = area;
        bestIdx = idx;
      }
    }

    out[i] = series[bestIdx];
    prevIdx = bestIdx;
  }

  return out;
}

/// Gap-aware LTTB: downsample each finite run independently and insert NaN
/// separators so painters break across CQ-masked gaps (pyPhoTimeline parity).
Float64List lttbDownsampleGapAware(
  Float64List series,
  int length,
  int maxPoints,
) {
  if (length <= 0) return Float64List(0);
  final segments = finiteSegments1d(series, length);
  if (segments.isEmpty) {
    final out = Float64List(length.clamp(0, maxPoints < 1 ? 1 : maxPoints));
    for (var i = 0; i < out.length; i++) {
      out[i] = double.nan;
    }
    return out;
  }

  if (segments.length == 1 &&
      segments.first.start == 0 &&
      segments.first.end == length) {
    return lttbDownsampleUniform(series, length, maxPoints);
  }

  final effectiveMax = maxPoints < 2 ? 2 : maxPoints;
  final totalFinite = segments.fold<int>(0, (a, s) => a + (s.end - s.start));
  if (totalFinite <= 0) return Float64List(0);

  final pieces = <Float64List>[];
  var used = 0;
  for (var si = 0; si < segments.length; si++) {
    final seg = segments[si];
    final segLen = seg.end - seg.start;
    final remainingSegs = segments.length - si;
    final remainingBudget = effectiveMax - used - (remainingSegs - 1);
    // Reserve one slot per remaining separator and at least 2 pts per later seg.
    final minLater = (remainingSegs - 1) * 2;
    final budgetForThis = remainingBudget - minLater;
    var segPoints = (effectiveMax * segLen / totalFinite).round();
    if (segPoints < 2) segPoints = segLen >= 2 ? 2 : segLen;
    if (segPoints > budgetForThis && budgetForThis >= 1) {
      segPoints = budgetForThis < 2 && segLen >= 2 ? 2 : budgetForThis;
    }
    if (segPoints > segLen) segPoints = segLen;
    if (segPoints < 1) continue;

    final slice = Float64List(segLen);
    for (var i = 0; i < segLen; i++) {
      slice[i] = series[seg.start + i];
    }
    final ds = lttbDownsampleUniform(slice, segLen, segPoints);
    pieces.add(ds);
    used += ds.length;
    if (si < segments.length - 1 && used < effectiveMax) {
      pieces.add(Float64List.fromList(const [double.nan]));
      used += 1;
    }
  }

  var total = 0;
  for (final p in pieces) {
    total += p.length;
  }
  final out = Float64List(total);
  var o = 0;
  for (final p in pieces) {
    for (var i = 0; i < p.length; i++) {
      out[o++] = p[i];
    }
  }
  return out;
}

/// Downsample one channel after optional CQ masking.
Float64List prepareChannelSeries({
  required Float64List series,
  required int length,
  required int maxPoints,
  Uint8List? grades,
  bool maskPoorCq = true,
  bool gapAware = true,
}) {
  if (length <= 0) return Float64List(0);
  final work = Float64List(length);
  for (var i = 0; i < length; i++) {
    work[i] = series[i];
  }
  if (maskPoorCq && grades != null) {
    maskSeriesByCqGrades(work, grades, length);
  }
  return gapAware
      ? lttbDownsampleGapAware(work, length, maxPoints)
      : lttbDownsampleUniform(work, length, maxPoints);
}
