import 'dart:math' as math;
import 'dart:typed_data';

/// Live STFT window at [fs], matching pyPhoTimeline:
/// half of the offline 1024/512 pair, scaled by `fs/128`.
(int, int) liveSpectrogramWindow(double fs) {
  final scale = math.max(1.0, fs / 128.0);
  final nperseg = math.max(8, (512 * scale).round());
  final noverlap = math.min(nperseg - 1, (256 * scale).round());
  return (nperseg, noverlap);
}

/// Hop-grid plan for a live spectrogram over a rolling ring.
///
/// The cache key changes only when a new STFT column would appear, not on
/// every incoming sample.
class LiveSpectrogramPlan {
  const LiveSpectrogramPlan({
    required this.gridStart,
    required this.gridOrigin,
    required this.nperseg,
    required this.noverlap,
    required this.hopSamples,
    required this.nColsEst,
    required this.cacheKey,
  });

  final double gridStart;
  final double gridOrigin;
  final int nperseg;
  final int noverlap;
  final int hopSamples;
  final int nColsEst;
  final String cacheKey;

  static LiveSpectrogramPlan? plan({
    required double ringEarliest,
    required double ringLatest,
    required double fs,
    required double? gridOrigin,
    required List<String> channelNames,
  }) {
    if (fs <= 0 || ringLatest < ringEarliest) return null;
    final (nperseg, noverlap) = liveSpectrogramWindow(fs);
    final hopSamples = math.max(1, nperseg - noverlap);
    final hopSec = hopSamples / fs;
    final origin = gridOrigin ?? ringEarliest;
    final gridStart = origin + ((ringEarliest - origin) / hopSec).floor() * hopSec;
    final nSamplesEst = math.max(0, ((ringLatest - gridStart) * fs).round());
    final nColsEst = math.max(1, (nSamplesEst - nperseg) ~/ hopSamples + 1);
    final cacheKey = '$gridStart|$nColsEst|${channelNames.join(',')}';
    return LiveSpectrogramPlan(
      gridStart: gridStart,
      gridOrigin: origin,
      nperseg: nperseg,
      noverlap: noverlap,
      hopSamples: hopSamples,
      nColsEst: nColsEst,
      cacheKey: cacheKey,
    );
  }
}

/// Left-pad each channel by repeating its first sample.
List<Float64List> prependEdgeRepeat(List<Float64List> channels, int pad) {
  if (pad <= 0) {
    return [
      for (final ch in channels) Float64List.fromList(ch),
    ];
  }
  final out = <Float64List>[];
  for (final ch in channels) {
    final dest = Float64List(pad + ch.length);
    final edge = ch.isEmpty ? 0.0 : ch.first;
    for (var i = 0; i < pad; i++) {
      dest[i] = edge;
    }
    if (ch.isNotEmpty) dest.setRange(pad, dest.length, ch);
    out.add(dest);
  }
  return out;
}

/// Samples aligned to [gridStart], long enough for one STFT window.
///
/// [tUnixStart] is the time of index 0 after padding.
class PaddedSpectrogramSeries {
  const PaddedSpectrogramSeries({required this.channels, required this.tUnixStart});

  final List<Float64List> channels;
  final double tUnixStart;
}

PaddedSpectrogramSeries padLiveSpectrogramSeries({
  required List<Float64List> channels,
  required double firstSampleTime,
  required double gridStart,
  required double fs,
  required int nperseg,
}) {
  final pre = math.max(0, ((firstSampleTime - gridStart) * fs).round());
  var work = prependEdgeRepeat(channels, pre);
  var t0 = gridStart;
  final n = work.isEmpty ? 0 : work.first.length;
  if (n < nperseg) {
    final extra = nperseg - n;
    work = prependEdgeRepeat(work, extra);
    t0 = gridStart - extra / fs;
  }
  return PaddedSpectrogramSeries(channels: work, tUnixStart: t0);
}
