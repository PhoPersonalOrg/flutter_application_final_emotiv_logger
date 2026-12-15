import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

import 'spectrogram_result.dart';

/// Offline STFT defaults matching PhoPyMNEHelper / pyPhoTimeline.
const int kDefaultSpectrogramNperseg = 1024;
const int kDefaultSpectrogramNoverlap = 512;

/// Live STFT defaults (half of offline).
const int kLiveSpectrogramNperseg = 512;
const int kLiveSpectrogramNoverlap = 256;

/// Compute a multi-channel linear-Hz STFT spectrogram.
///
/// Mirrors pyPhoTimeline `compute_buffer_eeg_spectrogram`: Hann window, hop =
/// `nperseg - noverlap`, power = magnitude², times in Unix seconds.
SpectrogramResult? computeSpectrogram({
  required List<Float64List> samples2d,
  required List<String> chNames,
  required double fs,
  required double tUnixStart,
  int nperseg = kDefaultSpectrogramNperseg,
  int noverlap = kDefaultSpectrogramNoverlap,
  bool liveMode = false,
  List<String>? picks,
}) {
  if (samples2d.isEmpty || fs <= 0) return null;
  if (chNames.length != samples2d.length) {
    throw ArgumentError(
      'chNames (${chNames.length}) != samples2d channels (${samples2d.length})',
    );
  }

  var nper = nperseg;
  var nov = noverlap;
  if (liveMode &&
      nperseg == kDefaultSpectrogramNperseg &&
      noverlap == kDefaultSpectrogramNoverlap) {
    nper = kLiveSpectrogramNperseg;
    nov = kLiveSpectrogramNoverlap;
  }
  if (nov >= nper) {
    nov = nper ~/ 2;
  }

  final channelIndices = <int>[];
  final outNames = <String>[];
  if (picks == null || picks.isEmpty) {
    for (var i = 0; i < chNames.length; i++) {
      channelIndices.add(i);
      outNames.add(chNames[i]);
    }
  } else {
    for (final name in picks) {
      final i = chNames.indexOf(name);
      if (i >= 0) {
        channelIndices.add(i);
        outNames.add(name);
      }
    }
  }
  if (channelIndices.isEmpty) return null;

  final nSamples = samples2d.first.length;
  for (final ch in samples2d) {
    if (ch.length != nSamples) {
      throw ArgumentError('All channels must share the same sample count');
    }
  }
  if (nSamples < 8) return null;

  var nperEff = nper;
  if (!liveMode && nSamples < nperEff) {
    nperEff = nSamples;
    // Snap toward power-of-two when possible.
    final p2 = 1 << (math.log(nperEff) / math.ln2).floor();
    if (p2 >= 8 && p2 <= nperEff) nperEff = p2;
  }
  var novEff = math.min(nov, nperEff - 1);
  if (novEff < 0) novEff = 0;
  final hop = nperEff - novEff;
  if (hop <= 0) return null;

  // Live mode: left-pad short buffers to fixed nperseg so hop stays stable.
  // Repeat the first sample (EEG carries a DC offset; a zero pad saturates the
  // leading column).
  List<Float64List> work = samples2d;
  var pad = 0;
  if (liveMode && nSamples < nperEff) {
    pad = nperEff - nSamples;
    work = <Float64List>[
      for (var i = 0; i < samples2d.length; i++) Float64List(nperEff),
    ];
    for (var ci = 0; ci < work.length; ci++) {
      final src = samples2d[ci];
      final edge = src.isEmpty ? 0.0 : src.first;
      final dest = work[ci];
      for (var i = 0; i < pad; i++) {
        dest[i] = edge;
      }
      dest.setRange(pad, nperEff, src);
    }
  }

  final stft = STFT(nperEff, Window.hanning(nperEff));
  final freqCount = (nperEff ~/ 2) + 1;
  final freqs = Float64List(freqCount);
  for (var i = 0; i < freqCount; i++) {
    freqs[i] = stft.frequency(i, fs);
  }

  List<Float64List>? frameTimes;
  final sxx = <List<Float64List>>[];

  for (final ci in channelIndices) {
    final input = work[ci];
    final frames = <Float64List>[];
    final times = <double>[];
    var frameIndex = 0;
    stft.run(
      input,
      (Float64x2List freq) {
        final mags = freq.discardConjugates().magnitudes();
        final power = Float64List(mags.length);
        for (var i = 0; i < mags.length; i++) {
          final m = mags[i];
          power[i] = m * m;
        }
        frames.add(power);
        // Frame center time relative to (possibly padded) buffer start.
        final centerSample = pad > 0
            ? frameIndex * hop + nperEff / 2.0 - pad
            : frameIndex * hop + nperEff / 2.0;
        times.add(tUnixStart + centerSample / fs);
        frameIndex++;
      },
      hop,
    );

    // Transpose frames (T lists of F) → [F][T]
    final tCount = frames.length;
    final channelSxx = List<Float64List>.generate(
      freqCount,
      (f) {
        final row = Float64List(tCount);
        for (var ti = 0; ti < tCount; ti++) {
          row[ti] = frames[ti][f];
        }
        return row;
      },
      growable: false,
    );
    sxx.add(channelSxx);
    frameTimes ??= [Float64List.fromList(times)];
  }

  final t = frameTimes!.first;
  return SpectrogramResult(
    t: t,
    freqs: freqs,
    fs: fs,
    chNames: outNames,
    sxx: sxx,
    npersegEff: nperEff,
    noverlapEff: novEff,
    hopSamples: hop,
  );
}

/// Convert linear power to dB: `10 * log10(Sxx + eps)`.
Float64List powerToDb(Float64List power, {double eps = 1e-12}) {
  final out = Float64List(power.length);
  for (var i = 0; i < power.length; i++) {
    out[i] = 10.0 * math.log(power[i] + eps) / math.ln10;
  }
  return out;
}

List<Float64List> powerGridToDb(
  List<Float64List> grid, {
  double eps = 1e-12,
}) {
  return [
    for (final row in grid) powerToDb(row, eps: eps),
  ];
}
