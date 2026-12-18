import 'dart:async';

import 'package:flutter/foundation.dart';

import '../sinks/csv_sink.dart';
import '../sinks/pholog_lsl_sink.dart';
import '../sinks/pholog_outlet_meta.dart';
import '../sinks/xdf_sink.dart';
import 'pholog_messages.dart';

/// Routes a note or EventBoard tap to the log history, LSL, XDF, and CSV.
///
/// File writes no-op until a session directory is open. Samples taken before
/// that are kept in [lines] only.
class PhoLogController {
  PhoLogController({required CsvSink csv, required XdfSink xdf})
    : _csv = csv,
      _xdf = xdf;

  final CsvSink _csv;
  final XdfSink _xdf;
  final PhoLogLslSink _lsl = PhoLogLslSink();
  final ValueNotifier<List<PhoLogLine>> _lines =
      ValueNotifier<List<PhoLogLine>>(const []);

  ValueListenable<List<PhoLogLine>> get lines => _lines;

  Future<void> startOutlets({
    required bool enabled,
    required String hostname,
  }) {
    return _lsl.start(enabled: enabled, hostname: hostname);
  }

  Future<void> stopOutlets() => _lsl.stop();

  /// Captures the session-start LSL clock used as events.csv `LSL_Time_Offset` zero.
  void noteSessionOpened() {
    final clock = _lsl.tryLocalClock();
    if (clock != null) _csv.noteMarkerSessionClock(clock);
  }

  void logText(String message) {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    final now = DateTime.now();
    final stamp = formatLiveLogTimestamp(now);
    _append(stamp, trimmed);
    _record(
      liveStamp: stamp,
      liveMessage: trimmed,
      payload: trimmed,
      stream: PhoLogMarkerStream.text,
      now: now,
      push: _lsl.pushText,
    );
  }

  void logEvent({
    required String eventName,
    required String buttonText,
    required String offsetText,
    required bool? toggleOn,
  }) {
    final now = DateTime.now();
    final parts = buildEventLog(
      eventName: eventName,
      buttonText: buttonText,
      now: now,
      offsetText: offsetText,
      toggleOn: toggleOn,
    );
    final stamp = formatLiveLogTimestamp(parts.eventTime);
    _append(stamp, parts.displayMessage);
    _record(
      liveStamp: stamp,
      liveMessage: parts.displayMessage,
      payload: parts.payload,
      stream: PhoLogMarkerStream.event,
      now: now,
      push: _lsl.pushEvent,
    );
  }

  void _record({
    required String liveStamp,
    required String liveMessage,
    required String payload,
    required PhoLogMarkerStream stream,
    required DateTime now,
    required Future<void> Function(String message) push,
  }) {
    final lslTime = _lsl.tryLocalClock() ?? now.microsecondsSinceEpoch / 1e6;
    unawaited(push(payload).catchError((Object _) {}));
    try {
      _xdf.writeMarker(
        stream: stream,
        timestampSeconds: now.microsecondsSinceEpoch / 1e6,
        message: payload,
      );
    } catch (_) {}
    _csv.appendLiveLog(liveStamp, liveMessage);
    _csv.appendEvent(
      timestamp: formatEventsTimestamp(now),
      lslTime: lslTime,
      message: payload,
    );
  }

  void _append(String timestamp, String message) {
    final next = List<PhoLogLine>.of(_lines.value)
      ..add(PhoLogLine(timestamp: timestamp, message: message));
    _lines.value = next;
  }

  void dispose() {
    _lines.dispose();
  }
}
