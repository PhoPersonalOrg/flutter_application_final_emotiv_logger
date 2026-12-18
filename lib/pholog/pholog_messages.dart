// PhoLogToLabStreamingLayer marker payloads.
// Event strings match `send_eventboard_message`:
// `{event_name}|{button_text}|{naive_isoformat}` and, for toggles,
// `|TOGGLE:True` / `|TOGGLE:False`. A time offset is applied only to the
// datetime inside that string.

/// One row shown in the log history.
class PhoLogLine {
  const PhoLogLine({required this.timestamp, required this.message});

  final String timestamp;
  final String message;

  String get display => '[$timestamp] $message';
}

/// Display line plus the LSL/XDF/events.csv payload for one EventBoard tap.
class EventLogParts {
  const EventLogParts({
    required this.payload,
    required this.displayMessage,
    required this.eventTime,
  });

  final String payload;
  final String displayMessage;
  final DateTime eventTime;
}

/// Parse `5s`, `2m`, `1h`, or a bare number (seconds). Invalid text is `0`.
double parseTimeOffset(String? timeStr) {
  if (timeStr == null) return 0;
  final trimmed = timeStr.trim().toLowerCase();
  if (trimmed.isEmpty) return 0;
  final match = RegExp(r'^(\d+(?:\.\d+)?)\s*([smh]?)$').firstMatch(trimmed);
  if (match == null) return 0;
  final value = double.tryParse(match.group(1)!) ?? 0;
  final unit = match.group(2);
  switch (unit == null || unit.isEmpty ? 's' : unit) {
    case 'm':
      return value * 60;
    case 'h':
      return value * 3600;
    default:
      return value;
  }
}

/// Python `datetime.isoformat()` on a naive local datetime.
String formatNaiveIso(DateTime time) {
  final frac = time.millisecond * 1000 + time.microsecond;
  final base =
      '${_y(time.year)}-${_p2(time.month)}-${_p2(time.day)}'
      'T${_p2(time.hour)}:${_p2(time.minute)}:${_p2(time.second)}';
  if (frac == 0) return base;
  return '$base.${frac.toString().padLeft(6, '0')}';
}

/// Live log history stamp (`YYYY-MM-DD HH:MM:SS`), using [time]'s fields.
String formatLiveLogTimestamp(DateTime time) {
  final local = time.isUtc ? time.toLocal() : time;
  return '${_y(local.year)}-${_p2(local.month)}-${_p2(local.day)} '
      '${_p2(local.hour)}:${_p2(local.minute)}:${_p2(local.second)}';
}

/// events.csv `Timestamp` column: `YYYY-MM-DD hh:MM:SS.ffffff AM/PM` in local time.
String formatEventsTimestamp(DateTime time) {
  final local = time.isUtc ? time.toLocal() : time;
  final hour24 = local.hour;
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final ampm = hour24 >= 12 ? 'PM' : 'AM';
  final frac = local.millisecond * 1000 + local.microsecond;
  return '${_y(local.year)}-${_p2(local.month)}-${_p2(local.day)} '
      '${_p2(hour12)}:${_p2(local.minute)}:${_p2(local.second)}.'
      '${frac.toString().padLeft(6, '0')} $ampm';
}

/// Builds the EventBoard sample and the history line for one button tap.
///
/// [toggleOn] is null for instantaneous buttons. When set, the event name
/// gains `_START` or `_END` and the payload gains `|TOGGLE:True` / `False`.
EventLogParts buildEventLog({
  required String eventName,
  required String buttonText,
  required DateTime now,
  required String offsetText,
  required bool? toggleOn,
}) {
  final offsetSeconds = parseTimeOffset(offsetText);
  final micros = (offsetSeconds * 1000000).round();
  final eventTime = now.subtract(Duration(microseconds: micros));
  final sentName = toggleOn == null
      ? eventName
      : '$eventName${toggleOn ? '_START' : '_END'}';
  final buffer = StringBuffer(
    '$sentName|$buttonText|${formatNaiveIso(eventTime)}',
  );
  if (toggleOn != null) {
    buffer.write('|TOGGLE:${toggleOn ? 'True' : 'False'}');
  }
  final display = StringBuffer(
    toggleOn == null
        ? 'EventBoard: $buttonText ($eventName)'
        : 'EventBoard: $buttonText ${toggleOn ? 'ON' : 'OFF'} ($sentName)',
  );
  if (offsetSeconds > 0) {
    display.write(' [offset: -${offsetText.trim()}]');
  }
  return EventLogParts(
    payload: buffer.toString(),
    displayMessage: display.toString(),
    eventTime: eventTime,
  );
}

/// Excel-dialect CSV field (quote when the value contains comma, quote, or newline).
String csvField(String value) {
  if (value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}

String csvRow(List<String> fields) => fields.map(csvField).join(',');

String _p2(int n) => n.toString().padLeft(2, '0');

String _y(int year) => year.toString().padLeft(4, '0');
