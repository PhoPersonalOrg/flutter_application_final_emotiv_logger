/// One overview/detail interval on the shared Unix-seconds time axis.
class TrackInterval {
  const TrackInterval({
    required this.tStart,
    required this.tDuration,
    this.meta = const <String, Object?>{},
  });

  /// Interval start in Unix seconds.
  final double tStart;

  /// Interval duration in seconds (must be > 0 for visible spans).
  final double tDuration;

  /// Optional visualization / cache metadata (label, height, etc.).
  final Map<String, Object?> meta;

  double get tEnd => tStart + tDuration;

  bool overlaps(double windowStart, double windowEnd) {
    return tStart < windowEnd && tEnd > windowStart;
  }
}
