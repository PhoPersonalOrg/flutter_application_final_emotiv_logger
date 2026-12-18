import 'package:liblsl/lsl.dart';

import 'emotiv_lsl_outlet_meta.dart';
import 'lsl_sink.dart';
import 'pholog_outlet_meta.dart';

/// In-process `TextLogger` and `EventBoard` marker outlets.
///
/// Outlet create or push failures are swallowed by [PhoLogController] so file
/// logging still runs. These outlets do not need a headset identity.
class PhoLogLslSink {
  LSLStreamInfoWithMetadata? _textInfo;
  LSLStreamInfoWithMetadata? _eventInfo;
  LSLOutlet? _textOutlet;
  LSLOutlet? _eventOutlet;

  bool get textReady => _textOutlet != null;
  bool get eventReady => _eventOutlet != null;

  Future<void> start({
    required bool enabled,
    required String hostname,
  }) async {
    await stop();
    if (!enabled) return;

    final effectiveHostname = resolveLslHostname(hostname);
    final textSync = StreamStartSync.capture();
    final eventSync = StreamStartSync.capture();

    _textOutlet = await _openOutlet(
      name: PhoLogOutletMeta.textName,
      sourceId: PhoLogOutletMeta.textSourceId,
      hostname: effectiveHostname,
      sync: textSync,
      apply: PhoLogOutletDescApplier.applyText,
      onInfo: (info) => _textInfo = info,
    );
    _eventOutlet = await _openOutlet(
      name: PhoLogOutletMeta.eventName,
      sourceId: PhoLogOutletMeta.eventSourceId,
      hostname: effectiveHostname,
      sync: eventSync,
      apply: PhoLogOutletDescApplier.applyEvent,
      onInfo: (info) => _eventInfo = info,
    );
  }

  Future<LSLOutlet?> _openOutlet({
    required String name,
    required String sourceId,
    required String hostname,
    required StreamStartSync sync,
    required void Function(dynamic root, StreamStartSync sync) apply,
    required void Function(LSLStreamInfoWithMetadata info) onInfo,
  }) async {
    LSLStreamInfoWithMetadata? info;
    try {
      info = await LSL.createStreamInfo(
        streamName: name,
        streamType: LSLContentType.markers,
        channelCount: 1,
        sampleRate: 0,
        channelFormat: LSLChannelFormat.string,
        sourceId: sourceId,
        hostname: hostname,
      );
      try {
        apply(info.description.value, sync);
      } catch (_) {}
      final outlet = await LSL
          .createOutlet(streamInfo: info, chunkSize: 0, maxBuffer: 32)
          .timeout(const Duration(seconds: 5));
      onInfo(info);
      return outlet;
    } catch (_) {
      try {
        info?.destroy();
      } catch (_) {}
      return null;
    }
  }

  Future<void> pushText(String message) => _push(_textOutlet, message);

  Future<void> pushEvent(String message) => _push(_eventOutlet, message);

  Future<void> _push(LSLOutlet? outlet, String message) async {
    if (outlet == null) return;
    await outlet.pushSample([message]);
  }

  /// `lsl_local_clock()`, or null when liblsl is unavailable.
  double? tryLocalClock() {
    try {
      return LSL.localClock();
    } catch (_) {
      return null;
    }
  }

  Future<void> stop() async {
    try {
      await _textOutlet?.destroy();
    } catch (_) {}
    try {
      await _eventOutlet?.destroy();
    } catch (_) {}
    try {
      _textInfo?.destroy();
    } catch (_) {}
    try {
      _eventInfo?.destroy();
    } catch (_) {}
    _textOutlet = null;
    _eventOutlet = null;
    _textInfo = null;
    _eventInfo = null;
  }
}
