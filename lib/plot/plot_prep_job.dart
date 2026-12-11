import 'dart:typed_data';

/// Payload copied from the UI ring for off-isolate LTTB / CQ masking.
class PlotPrepJob {
  PlotPrepJob({
    required this.revision,
    required this.channelCount,
    required this.sampleCount,
    required this.channelMajorData,
    required this.channelMajorGrades,
    required this.maxPoints,
    required this.maskPoorCq,
    required this.gapAware,
    required this.latestOverallCq,
    required this.latestChannelGrades,
    required this.cqHistoryTiers,
    required this.cqHistoryChannelTiers,
    required this.lagSamples,
    required this.historyLength,
    required this.viewWindowSamples,
    required this.lastWallClockMs,
  });

  final int revision;
  final int channelCount;
  final int sampleCount;
  final Float64List channelMajorData;
  final Uint8List channelMajorGrades;
  final int maxPoints;
  final bool maskPoorCq;
  final bool gapAware;
  final int latestOverallCq;
  final Uint8List latestChannelGrades;
  final Uint8List cqHistoryTiers;
  final Uint8List cqHistoryChannelTiers;
  final int lagSamples;
  final int historyLength;
  final int viewWindowSamples;
  final int? lastWallClockMs;
}
