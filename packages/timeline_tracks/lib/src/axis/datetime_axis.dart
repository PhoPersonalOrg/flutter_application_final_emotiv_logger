import 'package:flutter/painting.dart';

/// Gap required between kept axis labels, in pixels.
const double dateTimeAxisLabelGap = 8;

/// Single label size. Crowding is avoided by spacing and omission.
const double dateTimeAxisFontSize = 11;

const TextStyle dateTimeAxisTextStyle = TextStyle(
  fontSize: dateTimeAxisFontSize,
  height: 1.0,
);

const Color dateTimeAxisContextLineColor = Color(0x47FFFFFF);
const Color dateTimeAxisDetailLineColor = Color(0x1FFFFFFF);

/// Coarser parent mark, or the finer mark chosen for the current zoom.
enum DateTimeAxisRank {
  detail,
  context,
}

/// One datetime tick in plot-local coordinates (0 is the left edge of the plot).
class DateTimeAxisTick {
  const DateTimeAxisTick({
    required this.unix,
    required this.rank,
    required this.label,
    required this.labelLeft,
    required this.drawLine,
  });

  /// Unix seconds, inside the requested window.
  final double unix;

  final DateTimeAxisRank rank;

  /// Empty when the tick is a line with no text.
  final String label;

  /// Left edge of [label] in plot pixels. Zero when [label] is empty.
  final double labelLeft;

  final bool drawLine;

  bool get hasLabel => label.isNotEmpty;
}

/// Width of [text] at [dateTimeAxisFontSize].
double measureDateTimeAxisLabel(String text) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: dateTimeAxisTextStyle),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Picks local-time ticks for a Unix-seconds window of [plotWidth] pixels.
///
/// The finest step whose widest detail label fits the narrowest gap is used.
/// Context labels sit at the start of the parent unit (`Tue 15`, `3 pm`,
/// `3:05 pm`) and shorten once before being dropped. Detail labels that would
/// crowd another kept label are omitted; their lines stay.
List<DateTimeAxisTick> layoutDateTimeAxis({
  required double tStart,
  required double tEnd,
  required double plotWidth,
  required double Function(String text) measureLabel,
}) {
  if (!plotWidth.isFinite || plotWidth <= 0) return const [];
  if (!tStart.isFinite || !tEnd.isFinite || tEnd <= tStart) return const [];

  final duration = tEnd - tStart;
  final startMs = (tStart * 1000).round();
  final endMs = (tEnd * 1000).round();
  if (endMs <= startMs) return const [];

  final startLocal = DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true).toLocal();
  _Step chosen = _steps.last;
  for (final step in _steps) {
    final gapPx = (step.nominalSeconds / duration) * plotWidth;
    final needed = measureLabel(_sampleDetail(step.unit)) + dateTimeAxisLabelGap;
    if (gapPx + 1e-6 >= needed) {
      chosen = step;
      break;
    }
  }

  final lines = <int, _Draft>{};

  void addLine(DateTime time, DateTimeAxisRank rank) {
    final ms = time.millisecondsSinceEpoch;
    if (ms < startMs || ms > endMs) return;
    final existing = lines[ms];
    if (existing == null) {
      lines[ms] = _Draft(time: time, rank: rank, drawLine: true);
    } else if (rank == DateTimeAxisRank.context) {
      existing.rank = DateTimeAxisRank.context;
    }
  }

  for (final time in _boundaries(startLocal, endMs, chosen.unit, chosen.multiple)) {
    addLine(time, DateTimeAxisRank.detail);
  }

  final contextUnit = chosen.contextUnit;
  final boxes = <_Box>[];
  final extras = <_Draft>[];

  double xOfMs(int ms) {
    final x = ((ms / 1000.0 - tStart) / duration) * plotWidth;
    if (x < 0) return 0;
    if (x > plotWidth) return plotWidth;
    return x;
  }

  bool hits(double left, double right) {
    for (final box in boxes) {
      if (left < box.right + dateTimeAxisLabelGap && right > box.left - dateTimeAxisLabelGap) {
        return true;
      }
    }
    return false;
  }

  String? chooseLabel(String full, String? short, double left, double spanPx) {
    final candidates = <String>[
      full,
      if (short != null && short.isNotEmpty && short != full) short,
    ];
    for (final text in candidates) {
      final width = measureLabel(text);
      if (width <= 0) continue;
      if (spanPx + 0.01 < width + dateTimeAxisLabelGap) continue;
      if (left + width > plotWidth + 0.01) continue;
      if (hits(left, left + width)) continue;
      return text;
    }
    return null;
  }

  if (contextUnit != null) {
    final bounds = _boundaries(startLocal, endMs, contextUnit, 1);
    for (final time in bounds) {
      addLine(time, DateTimeAxisRank.context);
    }
    for (var i = 0; i < bounds.length - 1; i++) {
      final spanStart = bounds[i];
      final spanEnd = bounds[i + 1];
      final start = spanStart.millisecondsSinceEpoch;
      final end = spanEnd.millisecondsSinceEpoch;
      final visStart = start < startMs ? startMs : start;
      final visEnd = end > endMs ? endMs : end;
      if (visEnd <= visStart) continue;
      final left = xOfMs(visStart);
      final spanPx = xOfMs(visEnd) - left;
      if (spanPx <= 0) continue;
      final texts = _contextTexts(spanStart, contextUnit);
      final chosenLabel = chooseLabel(texts.$1, texts.$2, left, spanPx);
      if (chosenLabel == null) continue;
      boxes.add(_Box(left, left + measureLabel(chosenLabel)));
      final line = (start >= startMs && start <= endMs) ? lines[start] : null;
      if (line != null) {
        line.label = chosenLabel;
        line.labelLeft = left;
      } else {
        extras.add(
          _Draft(
            time: DateTime.fromMillisecondsSinceEpoch(visStart, isUtc: true).toLocal(),
            rank: DateTimeAxisRank.context,
            drawLine: false,
          )
            ..label = chosenLabel
            ..labelLeft = left,
        );
      }
    }
  }

  final detailDrafts = lines.values.where((draft) => draft.rank == DateTimeAxisRank.detail).toList()
    ..sort((a, b) => a.time.compareTo(b.time));
  for (final draft in detailDrafts) {
    final text = _detailText(draft.time, chosen.unit);
    final width = measureLabel(text);
    if (width <= 0 || width > plotWidth) continue;
    final x = xOfMs(draft.time.millisecondsSinceEpoch);
    var left = x - width / 2;
    if (left < 0) left = 0;
    if (left + width > plotWidth) left = plotWidth - width;
    if (left < 0 || hits(left, left + width)) continue;
    draft.label = text;
    draft.labelLeft = left;
    boxes.add(_Box(left, left + width));
  }

  final all = [...lines.values, ...extras]..sort((a, b) {
      final byTime = a.time.compareTo(b.time);
      if (byTime != 0) return byTime;
      return a.rank.index.compareTo(b.rank.index);
    });

  return [
    for (final draft in all)
      DateTimeAxisTick(
        unix: _clampUnix(draft.time.millisecondsSinceEpoch / 1000.0, tStart, tEnd),
        rank: draft.rank,
        label: draft.label,
        labelLeft: draft.labelLeft,
        drawLine: draft.drawLine,
      ),
  ];
}

double _clampUnix(double unix, double tStart, double tEnd) {
  if (unix < tStart) return tStart;
  if (unix > tEnd) return tEnd;
  return unix;
}

class _Draft {
  _Draft({
    required this.time,
    required this.rank,
    required this.drawLine,
  });

  final DateTime time;
  DateTimeAxisRank rank;
  final bool drawLine;
  String label = '';
  double labelLeft = 0;
}

class _Box {
  const _Box(this.left, this.right);
  final double left;
  final double right;
}

enum _Unit { millisecond, second, minute, hour, day, week, month, year }

class _Step {
  const _Step(this.unit, this.multiple, this.contextUnit, this.nominalSeconds);
  final _Unit unit;
  final int multiple;
  final _Unit? contextUnit;
  final double nominalSeconds;
}

const List<_Step> _steps = [
  _Step(_Unit.millisecond, 100, _Unit.minute, 0.1),
  _Step(_Unit.millisecond, 500, _Unit.minute, 0.5),
  _Step(_Unit.second, 1, _Unit.minute, 1),
  _Step(_Unit.second, 5, _Unit.minute, 5),
  _Step(_Unit.second, 15, _Unit.minute, 15),
  _Step(_Unit.second, 30, _Unit.minute, 30),
  _Step(_Unit.minute, 1, _Unit.hour, 60),
  _Step(_Unit.minute, 5, _Unit.hour, 300),
  _Step(_Unit.minute, 15, _Unit.hour, 900),
  _Step(_Unit.minute, 30, _Unit.hour, 1800),
  _Step(_Unit.hour, 1, _Unit.day, 3600),
  _Step(_Unit.hour, 3, _Unit.day, 3 * 3600),
  _Step(_Unit.hour, 6, _Unit.day, 6 * 3600),
  _Step(_Unit.hour, 12, _Unit.day, 12 * 3600),
  _Step(_Unit.day, 1, _Unit.month, 86400),
  _Step(_Unit.week, 1, _Unit.month, 7 * 86400),
  _Step(_Unit.month, 1, _Unit.year, 28 * 86400),
  _Step(_Unit.year, 1, null, 365 * 86400),
];

const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

List<DateTime> _boundaries(DateTime startLocal, int endMs, _Unit unit, int multiple) {
  final bounds = <DateTime>[];
  var cursor = _floor(startLocal, unit, multiple);
  for (var i = 0; i < 8192; i++) {
    bounds.add(cursor);
    final next = _advance(cursor, unit, multiple);
    if (next == null) break;
    cursor = next;
    if (cursor.millisecondsSinceEpoch > endMs) {
      bounds.add(cursor);
      break;
    }
  }
  return bounds;
}

DateTime _floor(DateTime time, _Unit unit, int multiple) {
  switch (unit) {
    case _Unit.millisecond:
      final ms = time.millisecondsSinceEpoch;
      final mod = ms % multiple;
      final floored = mod == 0 ? ms : ms - mod;
      return DateTime.fromMillisecondsSinceEpoch(floored);
    case _Unit.second:
      final second = (time.second ~/ multiple) * multiple;
      return DateTime(time.year, time.month, time.day, time.hour, time.minute, second);
    case _Unit.minute:
      final minute = (time.minute ~/ multiple) * multiple;
      return DateTime(time.year, time.month, time.day, time.hour, minute);
    case _Unit.hour:
      final hour = (time.hour ~/ multiple) * multiple;
      return DateTime(time.year, time.month, time.day, hour);
    case _Unit.day:
      return DateTime(time.year, time.month, time.day);
    case _Unit.week:
      final monday = time.day - (time.weekday - DateTime.monday);
      return DateTime(time.year, time.month, monday);
    case _Unit.month:
      return DateTime(time.year, time.month);
    case _Unit.year:
      return DateTime(time.year);
  }
}

DateTime? _advance(DateTime time, _Unit unit, int multiple) {
  if (unit == _Unit.year && time.year > 9999 - multiple) return null;
  final DateTime next;
  switch (unit) {
    case _Unit.millisecond:
      next = DateTime.fromMillisecondsSinceEpoch(time.millisecondsSinceEpoch + multiple);
    case _Unit.second:
      next = DateTime(time.year, time.month, time.day, time.hour, time.minute, time.second + multiple);
    case _Unit.minute:
      next = DateTime(time.year, time.month, time.day, time.hour, time.minute + multiple);
    case _Unit.hour:
      next = DateTime(time.year, time.month, time.day, time.hour + multiple);
    case _Unit.day:
      next = DateTime(time.year, time.month, time.day + multiple);
    case _Unit.week:
      next = DateTime(time.year, time.month, time.day + 7);
    case _Unit.month:
      next = DateTime(time.year, time.month + multiple);
    case _Unit.year:
      next = DateTime(time.year + multiple);
  }
  if (!next.isAfter(time)) return null;
  return next;
}

String _detailText(DateTime time, _Unit unit) {
  switch (unit) {
    case _Unit.millisecond:
      return '${_hms(time)}.${time.millisecond ~/ 100}';
    case _Unit.second:
      return ':${time.second.toString().padLeft(2, '0')}';
    case _Unit.minute:
      return _hm(time);
    case _Unit.hour:
      return '${_h12(time)} ${_ampm(time)}';
    case _Unit.day:
    case _Unit.week:
      return '${_weekdays[time.weekday - 1]} ${time.day}';
    case _Unit.month:
      return _months[time.month - 1];
    case _Unit.year:
      return '${time.year}';
  }
}

String _sampleDetail(_Unit unit) {
  switch (unit) {
    case _Unit.millisecond:
      return '12:00:00.0';
    case _Unit.second:
      return ':00';
    case _Unit.minute:
      return '12:00';
    case _Unit.hour:
      return '12 pm';
    case _Unit.day:
    case _Unit.week:
      return 'Wed 28';
    case _Unit.month:
      return 'Sep';
    case _Unit.year:
      return '2026';
  }
}

/// Full label, then one shorter form when the span is too narrow.
(String, String?) _contextTexts(DateTime time, _Unit unit) {
  switch (unit) {
    case _Unit.minute:
      final hm = _hm(time);
      return ('$hm ${_ampm(time)}', hm);
    case _Unit.hour:
      final hour = '${_h12(time)}';
      return ('$hour ${_ampm(time)}', hour);
    case _Unit.day:
      return ('${_weekdays[time.weekday - 1]} ${time.day}', '${time.day}');
    case _Unit.month:
      return (_months[time.month - 1], null);
    case _Unit.year:
      return ('${time.year}', null);
    case _Unit.millisecond:
    case _Unit.second:
    case _Unit.week:
      return ('', null);
  }
}

int _h12(DateTime time) {
  final hour = time.hour % 12;
  return hour == 0 ? 12 : hour;
}

String _ampm(DateTime time) => time.hour >= 12 ? 'pm' : 'am';

String _hm(DateTime time) => '${_h12(time)}:${time.minute.toString().padLeft(2, '0')}';

String _hms(DateTime time) => '${_hm(time)}:${time.second.toString().padLeft(2, '0')}';
