import 'dart:typed_data';

/// STFT spectrogram tensor and hop metadata (pyPhoTimeline detail dict subset).
class SpectrogramResult {
  const SpectrogramResult({
    required this.t,
    required this.freqs,
    required this.fs,
    required this.chNames,
    required this.sxx,
    required this.npersegEff,
    required this.noverlapEff,
    required this.hopSamples,
  });

  /// Center time of each STFT frame (Unix seconds), length T.
  final Float64List t;

  /// Frequency bins in Hz, length F.
  final Float64List freqs;

  final double fs;
  final List<String> chNames;

  /// Power-like spectrogram `[C][F][T]` (magnitude²).
  final List<List<Float64List>> sxx;

  final int npersegEff;
  final int noverlapEff;
  final int hopSamples;

  int get channelCount => sxx.length;
  int get freqCount => freqs.length;
  int get timeCount => t.length;

  double get hopSeconds => hopSamples / fs;

  /// Average selected channels → `[F][T]`. Missing names are skipped.
  List<Float64List> averageChannels([List<String>? picks]) {
    final indices = <int>[];
    if (picks == null || picks.isEmpty) {
      for (var i = 0; i < chNames.length; i++) {
        indices.add(i);
      }
    } else {
      for (final name in picks) {
        final i = chNames.indexOf(name);
        if (i >= 0) indices.add(i);
      }
    }
    if (indices.isEmpty || timeCount == 0 || freqCount == 0) {
      return List<Float64List>.generate(
        freqCount,
        (_) => Float64List(timeCount),
        growable: false,
      );
    }

    final out = List<Float64List>.generate(
      freqCount,
      (_) => Float64List(timeCount),
      growable: false,
    );
    for (var f = 0; f < freqCount; f++) {
      for (var ti = 0; ti < timeCount; ti++) {
        var sum = 0.0;
        for (final c in indices) {
          sum += sxx[c][f][ti];
        }
        out[f][ti] = sum / indices.length;
      }
    }
    return out;
  }
}
