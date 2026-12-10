import 'package:flutter/material.dart';

/// Display / STFT knobs for a SPECTROGRAM track.
class SpectrogramTrackConfig {
  SpectrogramTrackConfig({
    this.freqMin = 1.0,
    this.freqMax = 40.0,
    this.groupChannels,
    this.nperseg = 1024,
    this.noverlap = 512,
    this.liveMode = false,
    this.labelGutterWidth = 34.0,
    this.rightPad = 6.0,
    this.dbLevels = (-20.0, 40.0),
    this.backgroundColor = const Color(0xFF14181F),
    List<Color>? colormap,
  }) : colormap = colormap ?? kViridisLut;

  final double freqMin;
  final double freqMax;

  /// Channels averaged for the displayed image; null = all.
  final List<String>? groupChannels;

  final int nperseg;
  final int noverlap;
  final bool liveMode;
  final double labelGutterWidth;
  final double rightPad;

  /// `(vmin, vmax)` in dB for colormap mapping.
  final (double, double) dbLevels;

  final Color backgroundColor;

  /// 256-entry ARGB colormap (viridis-like).
  final List<Color> colormap;

  SpectrogramTrackConfig copyWith({
    double? freqMin,
    double? freqMax,
    List<String>? groupChannels,
    (double, double)? dbLevels,
    bool? liveMode,
  }) {
    return SpectrogramTrackConfig(
      freqMin: freqMin ?? this.freqMin,
      freqMax: freqMax ?? this.freqMax,
      groupChannels: groupChannels ?? this.groupChannels,
      nperseg: nperseg,
      noverlap: noverlap,
      liveMode: liveMode ?? this.liveMode,
      labelGutterWidth: labelGutterWidth,
      rightPad: rightPad,
      dbLevels: dbLevels ?? this.dbLevels,
      backgroundColor: backgroundColor,
      colormap: colormap,
    );
  }
}

/// Compact 256-stop viridis-inspired LUT for spectrogram heatmaps.
final List<Color> kViridisLut = List<Color>.generate(256, (i) {
  final t = i / 255.0;
  // Piecewise approximation of viridis.
  final r = _lerpBytes(
    t,
    const [68, 59, 33, 94, 253],
    const [0.0, 0.25, 0.5, 0.75, 1.0],
  );
  final g = _lerpBytes(
    t,
    const [1, 82, 144, 201, 231],
    const [0.0, 0.25, 0.5, 0.75, 1.0],
  );
  final b = _lerpBytes(
    t,
    const [84, 139, 140, 98, 37],
    const [0.0, 0.25, 0.5, 0.75, 1.0],
  );
  return Color.fromARGB(255, r, g, b);
}, growable: false);

int _lerpBytes(double t, List<int> values, List<double> stops) {
  for (var i = 0; i < stops.length - 1; i++) {
    if (t <= stops[i + 1]) {
      final u = (t - stops[i]) / (stops[i + 1] - stops[i]);
      return (values[i] + (values[i + 1] - values[i]) * u).round().clamp(0, 255);
    }
  }
  return values.last;
}
