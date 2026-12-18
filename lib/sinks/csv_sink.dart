import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../acquisition/acquisition_feature_flags.dart';
import '../app/save_directory_access.dart';
import '../app/save_directory_policy.dart';
import '../decode/crypto_codec.dart';
import '../decode/device_identity.dart';
import '../decode/headset_config.dart';
import '../domain/samples.dart';
import '../pholog/pholog_messages.dart';
import 'recorder_identity.dart';
import 'sample_hub.dart';

/// Result of opening a session directory for CSV/raw logging.
class CsvSessionStart {
  const CsvSessionStart({
    required this.sessionPath,
    required this.usedFallback,
    this.message,
  });

  final String sessionPath;
  final bool usedFallback;
  final String? message;
}

/// Session-directory CSV/raw writer (`session.json`, `eeg.csv`, `motion.csv`,
/// `cq.csv`, `raw.csv`, `live_log.csv`, `events.csv`) with ordered flush on teardown.
class CsvSink {
  CsvSink({required this.hub});

  final SampleHub hub;

  Directory? _sessionDir;
  IOSink? _eeg;
  IOSink? _motion;
  IOSink? _cq;
  IOSink? _raw;
  RandomAccessFile? _liveLog;
  RandomAccessFile? _events;
  Timer? _flushTimer;
  StreamSubscription? _sub;

  /// Bumped on each [startSession]/[stop] so a late GPS fill cannot patch an
  /// old or closed session directory.
  int _sessionEpoch = 0;
  bool _closed = true;

  /// LSL clock captured when the session folder opens. events.csv offsets
  /// are relative to this value.
  double? _markerSessionLsl;

  /// Set after the pre-close snapshot so an in-flight flush cannot pull
  /// samples that belong to the next session.
  bool _cutSealed = false;

  /// True while [IOSink.flush] futures are outstanding. Dart forbids
  /// [IOSink.writeln]/[IOSink.add] until those complete.
  bool _flushing = false;
  bool _pendingDrain = false;
  Future<void>? _flushOp;

  String? get sessionPath => _sessionDir?.path;

  /// Opens writers under [saveDirectory], falling back to app documents if
  /// the custom path is unwritable. Throws only if both locations fail.
  Future<CsvSessionStart> startSession({
    required String? saveDirectory,
    required DeviceIdentity identity,
    HeadsetConfig? headsetConfig,
    int eegResolutionBits = CryptoCodec.defaultEegResolutionBits,
    HeadbandPosition headbandPosition = HeadbandPosition.top,
    int? negotiatedMtu,
  }) async {
    await stop();
    _closed = false;
    _cutSealed = false;

    final cfg =
        headsetConfig ??
        HeadsetConfig(
          headsetFirmware: identity.sessionKey.firmwareVersion,
          mode: identity.sessionKey.keyMode,
          serialHex: identity.btKeyHex,
          disSerialHex: identity.disSerialHex,
          eegResolutionBits: eegResolutionBits,
        );

    // iOS: ignore custom paths (File Provider / picker paths are not durable).
    // macOS: re-enter security-scoped access for the bookmarked folder.
    var preferred = effectiveSaveDirectory(saveDirectory);
    if (preferred != null) {
      preferred = await SaveDirectoryAccess.ensureAccess(preferred);
    }

    Object? customError;
    if (preferred != null) {
      try {
        final path = await _openUnder(
          Directory(preferred),
          identity,
          cfg: cfg,
          headbandPosition: headbandPosition,
          negotiatedMtu: negotiatedMtu,
        );
        return CsvSessionStart(
          sessionPath: path,
          usedFallback: false,
          message: 'CSV writing to $path',
        );
      } catch (e) {
        customError = e;
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    try {
      final path = await _openUnder(
        docs,
        identity,
        cfg: cfg,
        headbandPosition: headbandPosition,
        negotiatedMtu: negotiatedMtu,
      );
      final msg = customError == null
          ? 'CSV writing to app documents: $path'
          : 'CSV using app documents (custom path denied: $customError)';
      return CsvSessionStart(
        sessionPath: path,
        usedFallback: preferred != null,
        message: msg,
      );
    } catch (e) {
      _closed = true;
      throw StateError(
        'CSV unwritable (custom: $customError; app documents: $e)',
      );
    }
  }

  Future<String> _openUnder(
    Directory base,
    DeviceIdentity identity, {
    required HeadsetConfig cfg,
    required HeadbandPosition headbandPosition,
    required int? negotiatedMtu,
  }) async {
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    await _probeWritable(base);

    final startedAt = DateTime.now();
    final stamp = startedAt.toIso8601String().replaceAll(':', '-');
    final sessionDir = Directory('${base.path}/session_$stamp');
    await sessionDir.create(recursive: true);

    // Host/version only — never await GPS here. Location can present a
    // permission sheet or hang on a fix and would pin UI on Preparing.
    final recorder = await resolveRecorderHostIdentity();
    final meta = <String, Object?>{
      'deviceName': identity.deviceName,
      'device_id': recorder.deviceId,
      'app_version_name': recorder.appVersionName,
      'startedAt': startedAt.toIso8601String(),
      'recordingStatus': 'recording',
      'gps': null,
      'gps_status': 'disabled',
      'btKeyHex': identity.btKeyHex,
      'disSerialHex': identity.disSerialHex,
      'serialSource': 'ble_hex',
      'serialOrigin': identity.serialOrigin,
      'keyFingerprint': identity.keyFingerprint,
      'headsetFirmware': cfg.headsetFirmware,
      'headsetFirmwareHex': cfg.headsetFirmwareHex,
      'cryptoVersion': identity.sessionKey.isV4 ? 4 : 2,
      'headsetMode': cfg.mode,
      'headsetConfigHex': cfg.rawConfigHex,
      'eegResolutionBits': cfg.eegResolutionBits,
      'eegRateHz': cfg.eegRateHz.toDouble(),
      'motionRateHz': cfg.memsRateHz.toDouble(),
      'motionResolutionBits': cfg.memsResolutionBits,
      'headbandPosition': headbandPosition.storageValue,
      'negotiatedMtu': negotiatedMtu,
      'eegChannels': EegSample.channelNames,
      'motionChannels': MotionSample.channelNames,
      'cqChannels': EegSample.qualityChannelNames,
    };
    await File(
      '${sessionDir.path}/session.json',
    ).writeAsString(const JsonEncoder.withIndent('  ').convert(meta));

    _sessionEpoch++;
    final epoch = _sessionEpoch;
    _sessionDir = sessionDir;
    _eeg = File('${sessionDir.path}/eeg.csv').openWrite();
    _eeg!.writeln(
      'wall_ms,mono_us,counter,marker_hw,${EegSample.channelNames.join(',')}',
    );

    _motion = File('${sessionDir.path}/motion.csv').openWrite();
    _motion!.writeln(
      'wall_ms,mono_us,counter_mems,${MotionSample.channelNames.join(',')}',
    );

    _cq = File('${sessionDir.path}/cq.csv').openWrite();
    _cq!.writeln(
      'wall_ms,mono_us,counter,overall_cq,battery_pct,${EegSample.qualityChannelNames.join(',')}',
    );

    _raw = File('${sessionDir.path}/raw.csv').openWrite();
    _raw!.writeln('wall_ms,mono_us,kind,char_uuid,bytes');

    _liveLog = _openMarkerCsv(
      '${sessionDir.path}/live_log.csv',
      'Timestamp,Message',
    );
    _events = _openMarkerCsv(
      '${sessionDir.path}/events.csv',
      'Timestamp,LSL_Time,LSL_Time_Offset,Message',
    );
    _markerSessionLsl = null;

    _flushTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_closed) unawaited(flush());
    });
    _sub = hub.csvAvailable.listen((_) => _onCsvAvailable());
    // Samples queued while the previous writers were closed belong here.
    _drainUntilEmpty();
    // GPS capture is feature-flagged off (was hanging iOS prepare / permissions).
    if (AcquisitionFeatureFlags.gps) {
      unawaited(_fillGpsInBackground(epoch: epoch, sessionDir: sessionDir));
    }
    return sessionDir.path;
  }

  RandomAccessFile _openMarkerCsv(String path, String header) {
    final file = File(path).openSync(mode: FileMode.write);
    file.writeStringSync('$header\n');
    file.flushSync();
    return file;
  }

  /// Sets the zero point for events.csv `LSL_Time_Offset`.
  void noteMarkerSessionClock(double lslClock) {
    if (_closed || _events == null) return;
    _markerSessionLsl = lslClock;
  }

  /// Appends one log-history row. No-op when no session file is open.
  void appendLiveLog(String timestamp, String message) {
    _appendMarkerRow(_liveLog, [timestamp, message]);
  }

  /// Appends one marker sample row. No-op when no session file is open.
  void appendEvent({
    required String timestamp,
    required double lslTime,
    required String message,
  }) {
    if (_closed || _events == null) return;
    _markerSessionLsl ??= lslTime;
    final offset = lslTime - _markerSessionLsl!;
    _appendMarkerRow(_events, [
      timestamp,
      lslTime.toString(),
      offset.toString(),
      message,
    ]);
  }

  void _appendMarkerRow(RandomAccessFile? file, List<String> fields) {
    if (_closed || file == null) return;
    try {
      file.writeStringSync('${csvRow(fields)}\n');
      file.flushSync();
    } catch (_) {}
  }

  void _closeMarkerFiles() {
    for (final file in [_liveLog, _events]) {
      if (file == null) continue;
      try {
        file.flushSync();
      } catch (_) {}
      try {
        file.closeSync();
      } catch (_) {}
    }
    _liveLog = null;
    _events = null;
    _markerSessionLsl = null;
  }

  /// Patches [session.json] after Streaming is already up.
  Future<void> _fillGpsInBackground({
    required int epoch,
    required Directory sessionDir,
  }) async {
    final gps = await tryCaptureGps();
    if (_closed || epoch != _sessionEpoch) return;
    final metaFile = File('${sessionDir.path}/session.json');
    if (!await metaFile.exists()) return;
    try {
      final raw = jsonDecode(await metaFile.readAsString());
      if (raw is! Map) return;
      if (_closed || epoch != _sessionEpoch) return;
      final meta = Map<String, dynamic>.from(raw);
      meta['gps'] = gps.gps;
      meta['gps_status'] = gps.status;
      await metaFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(meta),
      );
    } catch (_) {}
  }

  Future<void> _probeWritable(Directory directory) async {
    final probe = File(
      '${directory.path}/.emotiv_write_probe_${DateTime.now().microsecondsSinceEpoch}',
    );
    await probe.writeAsString('ok');
    await probe.delete();
  }

  void _onCsvAvailable() {
    if (_closed) return;
    if (_flushing) {
      _pendingDrain = true;
      return;
    }
    _drain();
  }

  /// Pulls every CSV/raw sample already queued. Synchronous, so nothing new
  /// can arrive until the caller awaits.
  void _drainUntilEmpty() {
    while (_drain()) {}
  }

  /// Writes one batch from each CSV queue. Returns whether any sample was taken.
  bool _drain() {
    // Allow a final drain after [_closed] during [stop]; skip only once sinks
    // are torn down or the cut snapshot has been sealed.
    if (_cutSealed || _eeg == null) return false;
    final eeg = hub.takeCsvEeg();
    final motion = hub.takeCsvMotion();
    final raw = hub.takeCsvRaw();
    for (final s in eeg) {
      final wallMs = s.wallClock.millisecondsSinceEpoch;
      _eeg?.writeln(
        '$wallMs,${s.receiveMonoUs},${s.counter},${s.markerHw},${s.values.join(',')}',
      );
      _cq?.writeln(
        '$wallMs,${s.receiveMonoUs},${s.counter},${s.overallCq},${s.batteryPercent ?? ''},${s.contactQualityGrades.join(',')}',
      );
    }
    for (final s in motion) {
      _motion?.writeln(
        '${s.wallClock.millisecondsSinceEpoch},${s.receiveMonoUs},${s.counterMems},${s.values.join(',')}',
      );
    }
    for (final p in raw) {
      final uuid = p.characteristicUuid ?? '';
      _raw?.writeln(
        '${p.wallClock.millisecondsSinceEpoch},${p.receiveMonoUs},${p.kind.name},$uuid,${p.bytes.join(' ')}',
      );
    }
    return eeg.isNotEmpty || motion.isNotEmpty || raw.isNotEmpty;
  }

  Future<void> flush() async {
    final inFlight = _flushOp;
    if (inFlight != null) return inFlight;
    final op = _runFlush();
    _flushOp = op;
    try {
      await op;
    } finally {
      if (identical(_flushOp, op)) _flushOp = null;
    }
  }

  Future<void> _runFlush() async {
    if (_eeg == null) return;
    _flushing = true;
    try {
      // Re-drain/flush if samples arrived while IOSink.flush was bound.
      do {
        _pendingDrain = false;
        _drain();
        await _eeg?.flush();
        await _motion?.flush();
        await _cq?.flush();
        await _raw?.flush();
      } while (_pendingDrain && !_cutSealed && _eeg != null);
    } finally {
      _flushing = false;
    }
  }

  Future<void> stop() async {
    if (_closed && _eeg == null) return;
    _closed = true;
    _sessionEpoch++;
    _flushTimer?.cancel();
    _flushTimer = null;
    _closeMarkerFiles();
    // Snapshot everything already queued, then refuse further drains so
    // samples that arrive during close stay in the hub for the next session.
    _drainUntilEmpty();
    _cutSealed = true;
    await _sub?.cancel();
    _sub = null;
    final inFlight = _flushOp;
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {}
    }
    try {
      await _eeg?.flush();
      await _motion?.flush();
      await _cq?.flush();
      await _raw?.flush();
    } catch (_) {}
    try {
      await _eeg?.close();
    } catch (_) {}
    try {
      await _motion?.close();
    } catch (_) {}
    try {
      await _cq?.close();
    } catch (_) {}
    try {
      await _raw?.close();
    } catch (_) {}
    _eeg = null;
    _motion = null;
    _cq = null;
    _raw = null;
    _cutSealed = false;
    await _markSessionComplete();
    _sessionDir = null;
  }

  /// Updates [session.json] after a clean stop so relaunch can detect crashes.
  Future<void> _markSessionComplete() async {
    final dir = _sessionDir;
    if (dir == null) return;
    final metaFile = File('${dir.path}/session.json');
    if (!await metaFile.exists()) return;
    try {
      final raw = jsonDecode(await metaFile.readAsString());
      if (raw is! Map) return;
      final meta = Map<String, dynamic>.from(raw);
      meta['recordingStatus'] = 'complete';
      meta['endedAt'] = DateTime.now().toIso8601String();
      meta.remove('recoveryNote');
      await metaFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(meta),
      );
    } catch (_) {}
  }
}
