import 'package:flutter/material.dart';

import 'motion_normalize.dart';

/// Configuration for a MOTION stacked-lane track.
class MotionTrackConfig {
  const MotionTrackConfig({
    this.preferredChannels = const [
      'AccX',
      'AccY',
      'AccZ',
      'GyroX',
      'GyroY',
      'GyroZ',
    ],
    this.maxPointsPerSecond = 10.0,
    this.penWidth = 1.0,
    this.labelGutterWidth = 34.0,
    this.rightPad = 6.0,
    this.normalizationMode = ChannelNormalizationMode.groupMinMaxRange,
    this.normalizationGroups = kDefaultMotionNormalizationGroups,
    this.channelVisibility = const <String, bool>{},
    this.backgroundColor = const Color(0xFF14181F),
    this.channelColors = const [
      Color(0xFF64B5F6),
      Color(0xFF4FC3F7),
      Color(0xFF26C6DA),
      Color(0xFFFFCA28),
      Color(0xFFFFA726),
      Color(0xFFFF7043),
      Color(0xFF9CCC65),
      Color(0xFF66BB6A),
      Color(0xFF26A69A),
      Color(0xFF9C6ADE),
    ],
  });

  /// Preferred paint order (intersected with available series channels).
  final List<String> preferredChannels;

  /// Detail downsample rate (pyPhoTimeline offline MOTION uses 10 pts/s).
  final double maxPointsPerSecond;

  final double penWidth;
  final double labelGutterWidth;
  final double rightPad;
  final ChannelNormalizationMode normalizationMode;
  final List<List<String>> normalizationGroups;

  /// Per-channel visibility; missing keys default to visible.
  final Map<String, bool> channelVisibility;

  final Color backgroundColor;
  final List<Color> channelColors;

  bool isVisible(String channel) => channelVisibility[channel] ?? true;

  MotionTrackConfig copyWith({
    List<String>? preferredChannels,
    double? maxPointsPerSecond,
    double? penWidth,
    Map<String, bool>? channelVisibility,
  }) {
    return MotionTrackConfig(
      preferredChannels: preferredChannels ?? this.preferredChannels,
      maxPointsPerSecond: maxPointsPerSecond ?? this.maxPointsPerSecond,
      penWidth: penWidth ?? this.penWidth,
      labelGutterWidth: labelGutterWidth,
      rightPad: rightPad,
      normalizationMode: normalizationMode,
      normalizationGroups: normalizationGroups,
      channelVisibility: channelVisibility ?? this.channelVisibility,
      backgroundColor: backgroundColor,
      channelColors: channelColors,
    );
  }
}
