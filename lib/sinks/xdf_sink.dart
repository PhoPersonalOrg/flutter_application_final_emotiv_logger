import 'dart:async';
import 'dart:math';

import 'package:xdf/xdf.dart';

import '../app/settings.dart';
import '../domain/acquisition_health.dart';
import '../domain/samples.dart';
import 'lsl_sink.dart';
import 'sample_hub.dart';

/// LabRecorder timing constants (engine SHOULD parity).
const Duration xdfOffsetInterval = Duration(seconds: 5);
const Duration xdfBoundaryInterval = Duration(seconds: 10);

/// Writes `recording.xdf` into an existing session directory with the same
/// three streams LabRecorder would capture from [LslSink] outlets:
/// `Epoc X` (EEG), `Epoc X eQuality` (Raw), `Epoc X Motion` (Accelerometer).
class XdfSink {
  XdfSink({
    required this.hub,
    required this.onHealth,
  });

  final SampleHub hub;
  final void Function(AcquisitionHealth Function(AcquisitionHealth)) onHealth;

  XdfWriter? _writer;
  StreamSubscription<void>? _sub;
  Timer? _offsetTimer;
  Timer? _boundaryTimer;
  bool _active = false;

  int? _eegId;
  int? _qualityId;
  int? _motionId;

  TimestampCompressor? _eegTs;
  TimestampCompressor? _qualityTs;
  TimestampCompressor? _motionTs;

  double? _eegFirst;
  double? _eegLast;
  int _eegCount = 0;
  double? _qualityFirst;
  double? _qualityLast;
  int _qualityCount = 0;
  double? _motionFirst;
  double? _motionLast;
  int _motionCount = 0;

  final _eegOffsets = <(double, double)>[];
  final _qualityOffsets = <(double, double)>[];
  final _motionOffsets = <(double, double)>[];

  String? _path;

  String? get path => _path;

  /// Opens `recording.xdf` under [sessionDir] and writes StreamHeaders.
  ///
  /// No-op when [enabled] is false. Does not create the session directory —
  /// callers pass the CSV session path.
  Future<void> startSession({
    required bool enabled,
    required String? sessionDir,
    required String sourceId,
    String hostname = AppSettings.defaultHostname,
    double eegRateHz = EegSample.nominalRateHz,
    double motionRateHz = MotionSample.nominalRateHz,
  }) async {
    await stop();
    if (!enabled) {
      onHealth(
        (h) => h.copyWith(
          xdfMessage: 'XDF disabled in settings',
          clearXdfPath: true,
        ),
      );
      return;
    }
    if (sessionDir == null || sessionDir.isEmpty) {
      onHealth(
        (h) => h.copyWith(
          xdfMessage: 'XDF skipped: no session directory',
          clearXdfPath: true,
        ),
      );
      return;
    }

    final effectiveHostname = resolveLslHostname(hostname);
    // Uncompressed `.xdf` only — `.xdfz` buffers until close and is not
    // crash-survivable for live capture.
    final path = '$sessionDir/recording.xdf';
    _path = path;

    try {
      final writer = XdfWriter(path);
      _writer = writer;

      _eegId = 1;
      _qualityId = 2;
      _motionId = motionRateHz > 0 ? 3 : null;

      writer.writeStreamHeader(
        _eegId!,
        _streamHeaderXml(
          name: 'Epoc X',
          type: 'EEG',
          channelCount: EegSample.channelCount,
          nominalSrate: eegRateHz,
          channelFormat: 'float32',
          sourceId: sourceId,
          hostname: effectiveHostname,
          labels: EegSample.channelNames,
          unit: 'microvolts',
          channelType: 'EEG',
        ),
      );
      writer.writeStreamHeader(
        _qualityId!,
        _streamHeaderXml(
          name: EegSample.qualityStreamName,
          type: EegSample.qualityStreamType,
          channelCount: EegSample.channelCount,
          nominalSrate: eegRateHz,
          channelFormat: 'float32',
          sourceId: sourceId,
          hostname: effectiveHostname,
          labels: EegSample.qualityChannelNames,
          unit: 'cq',
          channelType: 'CQ',
        ),
      );
      if (_motionId != null) {
        writer.writeStreamHeader(
          _motionId!,
          _streamHeaderXml(
            name: 'Epoc X Motion',
            type: 'Accelerometer',
            channelCount: MotionSample.channelCount,
            nominalSrate: motionRateHz,
            channelFormat: 'float32',
            sourceId: sourceId,
            hostname: effectiveHostname,
            labels: MotionSample.channelNames,
            unit: 'raw',
            channelType: 'Accelerometer',
          ),
        );
      }

      _eegTs = TimestampCompressor(nominalSrate: eegRateHz);
      _qualityTs = TimestampCompressor(nominalSrate: eegRateHz);
      _motionTs = motionRateHz > 0
          ? TimestampCompressor(nominalSrate: motionRateHz)
          : null;

      _active = true;
      _sub = hub.xdfAvailable.listen((_) => _drain());
      _offsetTimer = Timer.periodic(xdfOffsetInterval, (_) => _writeOffsets());
      _boundaryTimer =
          Timer.periodic(xdfBoundaryInterval, (_) => _writeBoundary());

      onHealth(
        (h) => h.copyWith(
          xdfPath: path,
          xdfMessage:
              'XDF writing to $path (${eegRateHz.toStringAsFixed(0)}/${motionRateHz.toStringAsFixed(0)} Hz)',
        ),
      );
    } catch (e) {
      await _cleanupWriterOnly();
      onHealth(
        (h) => h.copyWith(
          xdfMessage: 'XDF unavailable: $e (acquisition continues)',
          clearXdfPath: true,
        ),
      );
    }
  }

  void _drain() {
    if (!_active || _writer == null) return;
    final writer = _writer!;

    final eegBatch = hub.takeXdfEeg();
    if (eegBatch.isNotEmpty && _eegId != null && _qualityId != null) {
      final eegTs = <double>[];
      final eegVals = <double>[];
      final cqTs = <double>[];
      final cqVals = <double>[];

      for (final s in eegBatch) {
        final raw = s.receiveMonoUs / 1e6;
        final enc = _eegTs!.compress(raw);
        eegTs.add(enc);
        eegVals.addAll(s.values);
        _noteStats(
          encoded: enc,
          compressor: _eegTs!,
          setFirst: (v) => _eegFirst ??= v,
          setLast: (v) => _eegLast = v,
        );
        _eegCount++;

        final qEnc = _qualityTs!.compress(raw);
        cqTs.add(qEnc);
        cqVals.addAll(s.qualityValues());
        _noteStats(
          encoded: qEnc,
          compressor: _qualityTs!,
          setFirst: (v) => _qualityFirst ??= v,
          setLast: (v) => _qualityLast = v,
        );
        _qualityCount++;
      }

      writer.writeDataChunkFloat32(
        streamId: _eegId!,
        timestamps: eegTs,
        multiplexed: eegVals,
        channelCount: EegSample.channelCount,
      );
      writer.writeDataChunkFloat32(
        streamId: _qualityId!,
        timestamps: cqTs,
        multiplexed: cqVals,
        channelCount: EegSample.channelCount,
      );
    }

    final motionBatch = hub.takeXdfMotion();
    if (_motionId != null && _motionTs != null && motionBatch.isNotEmpty) {
      final ts = <double>[];
      final vals = <double>[];
      for (final s in motionBatch) {
        final raw = s.receiveMonoUs / 1e6;
        final enc = _motionTs!.compress(raw);
        ts.add(enc);
        vals.addAll(s.values);
        _noteStats(
          encoded: enc,
          compressor: _motionTs!,
          setFirst: (v) => _motionFirst ??= v,
          setLast: (v) => _motionLast = v,
        );
        _motionCount++;
      }
      writer.writeDataChunkFloat32(
        streamId: _motionId!,
        timestamps: ts,
        multiplexed: vals,
        channelCount: MotionSample.channelCount,
      );
    } else if (_motionId == null) {
      hub.takeXdfMotion();
    }
  }

  void _noteStats({
    required double encoded,
    required TimestampCompressor compressor,
    required void Function(double) setFirst,
    required void Function(double) setLast,
  }) {
    final effective = compressor.effectiveAfterEncode(encoded);
    setFirst(effective);
    setLast(effective);
  }

  void _writeOffsets() {
    if (!_active || _writer == null) return;
    final now = DateTime.now().microsecondsSinceEpoch / 1e6;
    const offset = 0.0; // in-process: local mono clock already aligned
    final collection = now - offset;
    final writer = _writer!;
    if (_eegId != null) {
      writer.writeStreamOffset(_eegId!, now: now, offset: offset);
      _eegOffsets.add((collection, offset));
    }
    if (_qualityId != null) {
      writer.writeStreamOffset(_qualityId!, now: now, offset: offset);
      _qualityOffsets.add((collection, offset));
    }
    if (_motionId != null) {
      writer.writeStreamOffset(_motionId!, now: now, offset: offset);
      _motionOffsets.add((collection, offset));
    }
  }

  void _writeBoundary() {
    if (!_active || _writer == null) return;
    _writer!.writeBoundaryChunk();
  }

  Future<void> flush() async {
    _drain();
  }

  Future<void> stop() async {
    if (!_active && _writer == null) return;
    _active = false;
    _offsetTimer?.cancel();
    _offsetTimer = null;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    await _sub?.cancel();
    _sub = null;

    try {
      _drain();
    } catch (_) {}

    final writer = _writer;
    if (writer != null) {
      try {
        if (_eegId != null) {
          writer.writeStreamFooter(
            _eegId!,
            buildStreamFooterXml(
              firstTimestamp: _eegFirst ?? 0,
              lastTimestamp: _eegLast ?? 0,
              sampleCount: _eegCount,
              clockOffsets: List.of(_eegOffsets),
            ),
          );
        }
        if (_qualityId != null) {
          writer.writeStreamFooter(
            _qualityId!,
            buildStreamFooterXml(
              firstTimestamp: _qualityFirst ?? 0,
              lastTimestamp: _qualityLast ?? 0,
              sampleCount: _qualityCount,
              clockOffsets: List.of(_qualityOffsets),
            ),
          );
        }
        if (_motionId != null) {
          writer.writeStreamFooter(
            _motionId!,
            buildStreamFooterXml(
              firstTimestamp: _motionFirst ?? 0,
              lastTimestamp: _motionLast ?? 0,
              sampleCount: _motionCount,
              clockOffsets: List.of(_motionOffsets),
            ),
          );
        }
      } catch (_) {}
      try {
        writer.close();
      } catch (_) {}
    }

    final writtenPath = _path;
    _resetState();
    onHealth(
      (h) => h.copyWith(
        xdfMessage: writtenPath == null
            ? 'XDF stopped'
            : 'XDF closed ($writtenPath)',
      ),
    );
  }

  Future<void> _cleanupWriterOnly() async {
    _active = false;
    _offsetTimer?.cancel();
    _offsetTimer = null;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    await _sub?.cancel();
    _sub = null;
    try {
      _writer?.close();
    } catch (_) {}
    _resetState();
  }

  void _resetState() {
    _writer = null;
    _eegId = _qualityId = _motionId = null;
    _eegTs = _qualityTs = _motionTs = null;
    _eegFirst = _eegLast = null;
    _qualityFirst = _qualityLast = null;
    _motionFirst = _motionLast = null;
    _eegCount = _qualityCount = _motionCount = 0;
    _eegOffsets.clear();
    _qualityOffsets.clear();
    _motionOffsets.clear();
    _path = null;
  }

  String _streamHeaderXml({
    required String name,
    required String type,
    required int channelCount,
    required double nominalSrate,
    required String channelFormat,
    required String sourceId,
    required String hostname,
    required List<String> labels,
    required String unit,
    required String channelType,
  }) {
    final uid = _syntheticUid(name, sourceId);
    final createdAt = DateTime.now().microsecondsSinceEpoch / 1e6;
    final channels = StringBuffer();
    for (final label in labels) {
      channels.write(
        '<channel><label>$label</label><unit>$unit</unit><type>$channelType</type></channel>',
      );
    }
    return '<?xml version="1.0"?>'
        '<info>'
        '<name>$name</name>'
        '<type>$type</type>'
        '<channel_count>$channelCount</channel_count>'
        '<nominal_srate>$nominalSrate</nominal_srate>'
        '<channel_format>$channelFormat</channel_format>'
        '<source_id>$sourceId</source_id>'
        '<uid>$uid</uid>'
        '<session_id>default</session_id>'
        '<hostname>$hostname</hostname>'
        '<created_at>$createdAt</created_at>'
        '<version>1.0</version>'
        '<desc><channels>${channels.toString()}</channels></desc>'
        '</info>';
  }

  String _syntheticUid(String name, String sourceId) {
    final seed = '$name|$sourceId|${DateTime.now().microsecondsSinceEpoch}';
    final rnd = Random(seed.hashCode);
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}
