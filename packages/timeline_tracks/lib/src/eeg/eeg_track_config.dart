import 'package:flutter/material.dart';

/// Stacked-lane EEG waveform display knobs.
class EegTrackConfig {
  const EegTrackConfig({
    this.preferredChannels = const [
      'AF3',
      'F7',
      'F3',
      'FC5',
      'T7',
      'P7',
      'O1',
      'O2',
      'P8',
      'T8',
      'FC6',
      'F4',
      'F8',
      'AF4',
    ],
    this.maxPointsPerSecond = 64,
    this.penWidth = 1.0,
    this.labelGutterWidth = 34,
    this.rightPad = 6,
    this.backgroundColor = const Color(0xFF14181F),
    this.channelColors = const [
      Color(0xFF64B5F6),
      Color(0xFF4FC3F7),
      Color(0xFF4DD0E1),
      Color(0xFF4DB6AC),
      Color(0xFF81C784),
      Color(0xFFAED581),
      Color(0xFFFFD54F),
      Color(0xFFFFB74D),
      Color(0xFFFF8A65),
      Color(0xFFE57373),
      Color(0xFFF06292),
      Color(0xFFBA68C8),
      Color(0xFF9575CD),
      Color(0xFF7986CB),
    ],
  });

  final List<String> preferredChannels;
  final double maxPointsPerSecond;
  final double penWidth;
  final double labelGutterWidth;
  final double rightPad;
  final Color backgroundColor;
  final List<Color> channelColors;

  bool isVisible(String channel) => true;

  EegTrackConfig copyWith({double? maxPointsPerSecond, Color? backgroundColor, List<String>? preferredChannels}) {
    return EegTrackConfig(
      preferredChannels: preferredChannels ?? this.preferredChannels,
      maxPointsPerSecond: maxPointsPerSecond ?? this.maxPointsPerSecond,
      penWidth: penWidth,
      labelGutterWidth: labelGutterWidth,
      rightPad: rightPad,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      channelColors: channelColors,
    );
  }
}
