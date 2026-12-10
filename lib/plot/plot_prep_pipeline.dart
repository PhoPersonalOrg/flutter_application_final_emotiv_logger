import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'live_eeg_ring_buffer.dart';
import 'plot_downsample.dart';
import 'plot_isolation.dart';
import 'plot_prep_job.dart';

export 'plot_prep_job.dart';

/// Dedicated isolate worker for plot prep (LTTB + CQ gap masking).
///
/// Keeps the UI isolate free for BLE / sink work. Results are drop-oldest:
/// only the newest completed revision is applied by `LiveEegPlotNotifier`.
class PlotPrepPipeline {
  PlotPrepPipeline();

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _resultPort;
  StreamSubscription? _resultSub;
  final _results = StreamController<LiveEegPlotSnapshot>.broadcast();
  final _ready = Completer<void>();
  int _inFlight = 0;
  int _droppedStale = 0;
  PlotPrepJob? _pending;

  Stream<LiveEegPlotSnapshot> get results => _results.stream;
  int get inFlight => _inFlight;
  int get droppedStale => _droppedStale;

  Future<void> start() async {
    if (_isolate != null) return;
    final handshake = ReceivePort();
    _resultPort = ReceivePort();
    _isolate = await Isolate.spawn(
      _workerMain,
      _Bootstrap(handshake.sendPort, _resultPort!.sendPort),
    );
    _workerPort = await handshake.first as SendPort;
    handshake.close();
    _resultSub = _resultPort!.listen((message) {
      _inFlight = (_inFlight - 1).clamp(0, 1 << 20);
      if (message is LiveEegPlotSnapshot && !_results.isClosed) {
        _results.add(message);
      }
      _flushPending();
    });
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Fire-and-forget prep. Coalesces to at most one queued job behind in-flight.
  void submit(PlotPrepJob job) {
    final port = _workerPort;
    if (port == null) {
      final snap = prepareSnapshotSync(job);
      if (!_results.isClosed) _results.add(snap);
      return;
    }
    if (_inFlight > 0) {
      if (_pending != null) _droppedStale++;
      _pending = job;
      return;
    }
    _inFlight++;
    port.send(job);
  }

  void _flushPending() {
    final pending = _pending;
    if (pending == null || _inFlight > 0) return;
    _pending = null;
    _inFlight++;
    _workerPort?.send(pending);
  }

  Future<void> dispose() async {
    await _resultSub?.cancel();
    _resultSub = null;
    _resultPort?.close();
    _resultPort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
    _pending = null;
    await _results.close();
  }

  /// Pure prep used by the worker and sync tests.
  static LiveEegPlotSnapshot prepareSnapshotSync(PlotPrepJob job) {
    final sw = Stopwatch()..start();
    final channels = List<Float64List>.generate(job.channelCount, (c) {
      final base = c * job.sampleCount;
      final series = Float64List(job.sampleCount);
      final grades = Uint8List(job.sampleCount);
      for (var i = 0; i < job.sampleCount; i++) {
        series[i] = job.channelMajorData[base + i];
        grades[i] = job.channelMajorGrades[base + i];
      }
      return prepareChannelSeries(
        series: series,
        length: job.sampleCount,
        maxPoints: job.maxPoints,
        grades: grades,
        maskPoorCq: job.maskPoorCq,
        gapAware: job.gapAware,
      );
    }, growable: false);
    final prepMicros = sw.elapsedMicroseconds;
    PlotPaintBudget.recordPrep(prepMicros);

    return LiveEegPlotSnapshot(
      revision: job.revision,
      channelCount: job.channelCount,
      sampleCount: job.sampleCount,
      downsampledChannels: channels,
      latestOverallCq: job.latestOverallCq,
      latestChannelGrades: Uint8List.fromList(job.latestChannelGrades),
      cqHistoryTiers: Uint8List.fromList(job.cqHistoryTiers),
      cqHistoryChannelTiers: Uint8List.fromList(job.cqHistoryChannelTiers),
      lagSamples: job.lagSamples,
      historyLength: job.historyLength,
      viewWindowSamples: job.viewWindowSamples,
      lastWallClock: job.lastWallClockMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(job.lastWallClockMs!),
      prepMicros: prepMicros,
    );
  }

  static void _workerMain(_Bootstrap boot) {
    final inbox = ReceivePort();
    boot.handshake.send(inbox.sendPort);
    inbox.listen((message) {
      if (message is PlotPrepJob) {
        boot.results.send(prepareSnapshotSync(message));
      }
    });
  }
}

class _Bootstrap {
  const _Bootstrap(this.handshake, this.results);
  final SendPort handshake;
  final SendPort results;
}
