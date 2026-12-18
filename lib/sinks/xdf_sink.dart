import 'dart:async';
import 'dart:typed_data';

import 'package:xdf/xdf.dart';

import '../app/settings.dart';
import '../decode/crypto_codec.dart';
import '../decode/headset_config.dart';
import '../domain/acquisition_health.dart';
import '../domain/samples.dart';
import 'emotiv_lsl_outlet_meta.dart';
import 'lsl_sink.dart';
import 'pholog_outlet_meta.dart';
import 'sample_hub.dart';

/// LabRecorder timing constants (engine SHOULD parity).
const Duration xdfOffsetInterval = Duration(seconds: 5);
const Duration xdfBoundaryInterval = Duration(seconds: 10);

/// Writes `recording.xdf` into an existing session directory with the same
/// three streams LabRecorder would capture from emotiv-lsl outlets:
/// `Epoc X` (EEG), `Epoc X eQuality` (Raw), `Epoc X Motion` (SIGNAL).
class XdfSink {
  XdfSink({required this.hub, required this.onHealth});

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
  int? _textId;
  int? _eventId;

  TimestampCompressor? _eegTs;
  TimestampCompressor? _qualityTs;
  TimestampCompressor? _motionTs;
  TimestampCompressor? _textTs;
  TimestampCompressor? _eventTs;

  double? _eegFirst;
  double? _eegLast;
  int _eegCount = 0;
  double? _qualityFirst;
  double? _qualityLast;
  int _qualityCount = 0;
  double? _motionFirst;
  double? _motionLast;
  int _motionCount = 0;
  double? _textFirst;
  double? _textLast;
  int _textCount = 0;
  double? _eventFirst;
  double? _eventLast;
  int _eventCount = 0;

  final _eegOffsets = <(double, double)>[];
  final _qualityOffsets = <(double, double)>[];
  final _motionOffsets = <(double, double)>[];
  final _textOffsets = <(double, double)>[];
  final _eventOffsets = <(double, double)>[];

  String? _path;

  String? get path => _path;

  /// Opens `recording.xdf` under [sessionDir] and writes StreamHeaders.
  ///
  /// No-op when [enabled] is false. Does not create the session directory —
  /// callers pass the CSV session path.
  Future<void> startSession({
    required bool enabled,
    required String? sessionDir,
    required Uint8List keyBytes,
    required String btKeyHex,
    required HeadsetConfig headsetConfig,
    required bool isV4,
    HeadbandPosition headbandPosition = HeadbandPosition.top,
    String hostname = AppSettings.defaultHostname,
    double? eegRateHz,
    double? motionRateHz,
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
    final effectiveEegHz = eegRateHz ?? headsetConfig.eegRateHz.toDouble();
    final effectiveMotionHz =
        motionRateHz ?? headsetConfig.memsRateHz.toDouble();
    // Uncompressed `.xdf` only — `.xdfz` buffers until close and is not
    // crash-survivable for live capture.
    final path = '$sessionDir/recording.xdf';
    _path = path;

    try {
      final writer = XdfWriter(path);
      _writer = writer;

      _eegId = 1;
      _qualityId = 2;
      _motionId = effectiveMotionHz > 0 ? 3 : null;
      _textId = (_motionId ?? _qualityId!) + 1;
      _eventId = _textId! + 1;

      final sync = StreamStartSync.capture();
      final ctx = EmotivLslOutletContext(
        sourceId: EmotivLslOutletMeta.lslSourceId(keyBytes),
        hostname: effectiveHostname,
        sync: sync,
        device: EmotivLslDeviceDesc.fromSession(
          btKeyHex: btKeyHex,
          config: headsetConfig,
          isV4: isV4,
        ),
        headband: headbandPosition,
        eegRateHz: effectiveEegHz,
        motionRateHz: effectiveMotionHz,
        adcDiv: EmotivLslOutletMeta.adcDivForResolution(
          headsetConfig.eegResolutionBits,
        ),
        createdAt: sync.lslLocalOffsetSeconds,
      );

      writer.writeStreamHeader(
        _eegId!,
        EmotivLslOutletXml.buildEegInfoXml(ctx),
      );
      writer.writeStreamHeader(
        _qualityId!,
        EmotivLslOutletXml.buildQualityInfoXml(ctx),
      );
      if (_motionId != null) {
        writer.writeStreamHeader(
          _motionId!,
          EmotivLslOutletXml.buildMotionInfoXml(ctx),
        );
      }
      writer.writeStreamHeader(
        _textId!,
        PhoLogOutletXml.buildTextInfoXml(
          hostname: effectiveHostname,
          sync: sync,
        ),
      );
      writer.writeStreamHeader(
        _eventId!,
        PhoLogOutletXml.buildEventInfoXml(
          hostname: effectiveHostname,
          sync: sync,
        ),
      );

      _eegTs = TimestampCompressor(nominalSrate: effectiveEegHz);
      _qualityTs = TimestampCompressor(nominalSrate: effectiveEegHz);
      _motionTs = effectiveMotionHz > 0
          ? TimestampCompressor(nominalSrate: effectiveMotionHz)
          : null;
      _textTs = TimestampCompressor(nominalSrate: 0);
      _eventTs = TimestampCompressor(nominalSrate: 0);

      _active = true;
      _sub = hub.xdfAvailable.listen((_) => _drain());
      // Samples queued while the previous writer was closed belong here.
      _drainUntilEmpty();
      _offsetTimer = Timer.periodic(xdfOffsetInterval, (_) => _writeOffsets());
      _boundaryTimer = Timer.periodic(
        xdfBoundaryInterval,
        (_) => _writeBoundary(),
      );

      onHealth(
        (h) => h.copyWith(
          xdfPath: path,
          xdfMessage:
              'XDF writing to $path (${effectiveEegHz.toStringAsFixed(0)}/${effectiveMotionHz.toStringAsFixed(0)} Hz)',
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

  /// Pulls every XDF sample already queued. Synchronous, so nothing new can
  /// arrive until the caller awaits.
  void _drainUntilEmpty() {
    while (_drain()) {}
  }

  /// Writes one batch from each XDF queue. Returns whether any sample was taken.
  ///
  /// [flush] stays a single call. [stop] and a new [startSession] loop until
  /// the queues are empty while the writer is still active.
  bool _drain() {
    if (!_active || _writer == null) return false;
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
    return eegBatch.isNotEmpty || motionBatch.isNotEmpty;
  }

  /// Appends one irregular string sample onto TextLogger or EventBoard.
  ///
  /// [timestampSeconds] uses the same epoch-second clock as EEG `receiveMonoUs`.
  /// No-op when the writer is closed. Samples taken before the file opens are
  /// not queued.
  void writeMarker({
    required PhoLogMarkerStream stream,
    required double timestampSeconds,
    required String message,
  }) {
    if (!_active || _writer == null) return;
    final isText = stream == PhoLogMarkerStream.text;
    final id = isText ? _textId : _eventId;
    final compressor = isText ? _textTs : _eventTs;
    if (id == null || compressor == null) return;
    final encoded = compressor.compress(timestampSeconds);
    _writer!.writeDataChunkString(
      streamId: id,
      timestamps: [encoded],
      samples: [
        [message],
      ],
      channelCount: 1,
    );
    _noteStats(
      encoded: encoded,
      compressor: compressor,
      setFirst: (v) {
        if (isText) {
          _textFirst ??= v;
        } else {
          _eventFirst ??= v;
        }
      },
      setLast: (v) {
        if (isText) {
          _textLast = v;
        } else {
          _eventLast = v;
        }
      },
    );
    if (isText) {
      _textCount++;
    } else {
      _eventCount++;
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
    if (_textId != null) {
      writer.writeStreamOffset(_textId!, now: now, offset: offset);
      _textOffsets.add((collection, offset));
    }
    if (_eventId != null) {
      writer.writeStreamOffset(_eventId!, now: now, offset: offset);
      _eventOffsets.add((collection, offset));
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
    // Drain while the writer is still active. Deactivate before the first
    // await so samples that arrive during close stay queued for the next file.
    try {
      _drainUntilEmpty();
    } catch (_) {}
    _active = false;
    _offsetTimer?.cancel();
    _offsetTimer = null;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    await _sub?.cancel();
    _sub = null;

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
        if (_textId != null) {
          writer.writeStreamFooter(
            _textId!,
            buildStreamFooterXml(
              firstTimestamp: _textFirst ?? 0,
              lastTimestamp: _textLast ?? 0,
              sampleCount: _textCount,
              clockOffsets: List.of(_textOffsets),
            ),
          );
        }
        if (_eventId != null) {
          writer.writeStreamFooter(
            _eventId!,
            buildStreamFooterXml(
              firstTimestamp: _eventFirst ?? 0,
              lastTimestamp: _eventLast ?? 0,
              sampleCount: _eventCount,
              clockOffsets: List.of(_eventOffsets),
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
    _eegId = _qualityId = _motionId = _textId = _eventId = null;
    _eegTs = _qualityTs = _motionTs = _textTs = _eventTs = null;
    _eegFirst = _eegLast = null;
    _qualityFirst = _qualityLast = null;
    _motionFirst = _motionLast = null;
    _textFirst = _textLast = null;
    _eventFirst = _eventLast = null;
    _eegCount = _qualityCount = _motionCount = _textCount = _eventCount = 0;
    _eegOffsets.clear();
    _qualityOffsets.clear();
    _motionOffsets.clear();
    _textOffsets.clear();
    _eventOffsets.clear();
    _path = null;
  }
}
