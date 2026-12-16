import 'package:flutter_test/flutter_test.dart';
import 'package:timeline_tracks/timeline_tracks.dart';

/// Matches the widest detail samples (`:00` is 3, `12 pm` / `12:00` are 5,
/// `12:00:00.0` is 10) so step selection is deterministic.
double _measure(String text) => text.length * 7.0;

double _unix(DateTime local) => local.millisecondsSinceEpoch / 1000.0;

DateTime _local(double unix) {
  return DateTime.fromMillisecondsSinceEpoch((unix * 1000).round(), isUtc: true).toLocal();
}

List<DateTimeAxisTick> _layout(DateTime start, DateTime end, double plotWidth) {
  return layoutDateTimeAxis(
    tStart: _unix(start),
    tEnd: _unix(end),
    plotWidth: plotWidth,
    measureLabel: _measure,
  );
}

void _expectInside(List<DateTimeAxisTick> ticks, double start, double end) {
  for (final tick in ticks) {
    expect(tick.unix, greaterThanOrEqualTo(start - 1e-3));
    expect(tick.unix, lessThanOrEqualTo(end + 1e-3));
  }
}

void _expectLabelsSeparated(List<DateTimeAxisTick> ticks) {
  final labeled = ticks.where((tick) => tick.hasLabel).toList()
    ..sort((a, b) => a.labelLeft.compareTo(b.labelLeft));
  for (var i = 1; i < labeled.length; i++) {
    final prevRight = labeled[i - 1].labelLeft + _measure(labeled[i - 1].label);
    expect(
      labeled[i].labelLeft,
      greaterThanOrEqualTo(prevRight + dateTimeAxisLabelGap - 0.01),
      reason: '"${labeled[i - 1].label}" crowds "${labeled[i].label}"',
    );
  }
}

double _minLineSpacing(List<DateTimeAxisTick> ticks) {
  final times = ticks.where((tick) => tick.drawLine).map((tick) => tick.unix).toList()..sort();
  expect(times.length, greaterThan(1));
  var minGap = double.infinity;
  for (var i = 1; i < times.length; i++) {
    final gap = times[i] - times[i - 1];
    if (gap < minGap) minGap = gap;
  }
  return minGap;
}

/// Width where a 1-hour step fits and a 30-minute step does not.
///
/// Both samples are 5 characters (`12 pm`, `12:00`) at 7 px, so they need
/// 43 px. The hour gap is fixed at 60 px and the half-hour gap at 30 px.
double _hourStepWidth(Duration span) => 60 * span.inMilliseconds / 3600000;

({DateTime day, int hour})? _findSkippedHour(int year) {
  for (var month = 1; month <= 12; month++) {
    final days = DateTime(year, month + 1, 0).day;
    for (var day = 1; day <= days; day++) {
      for (var hour = 0; hour < 24; hour++) {
        final built = DateTime(year, month, day, hour);
        if (built.year != year || built.month != month || built.day != day || built.hour != hour) {
          return (day: DateTime(year, month, day), hour: hour);
        }
      }
    }
  }
  return null;
}

bool _civilHourExists(DateTime day, int hour) {
  if (hour < 0 || hour > 23) return false;
  final built = DateTime(day.year, day.month, day.day, hour);
  return built.year == day.year && built.month == day.month && built.day == day.day && built.hour == hour;
}

void main() {
  test('60s window uses second ticks and keeps labels apart', () {
    final start = DateTime(2026, 6, 15, 15, 5);
    final end = start.add(const Duration(seconds: 60));
    final ticks = _layout(start, end, 800);

    final spacing = _minLineSpacing(ticks);
    expect(spacing, greaterThanOrEqualTo(1 - 1e-6));
    expect(spacing, lessThan(60));
    expect(ticks.any((tick) => tick.rank == DateTimeAxisRank.detail && tick.label.startsWith(':')), isTrue);
    _expectLabelsSeparated(ticks);
    _expectInside(ticks, _unix(start), _unix(end));
  });

  test('8h window crossing midnight draws a day line and hour ticks', () {
    final midnight = DateTime(2026, 6, 15);
    final start = midnight.subtract(const Duration(hours: 4));
    final end = midnight.add(const Duration(hours: 4));
    final ticks = _layout(start, end, _hourStepWidth(end.difference(start)));

    final dayLine = ticks.where((tick) {
      return tick.drawLine &&
          tick.rank == DateTimeAxisRank.context &&
          (tick.unix - _unix(midnight)).abs() < 1e-3;
    });
    expect(dayLine, isNotEmpty);
    expect(dayLine.single.label, anyOf('Mon 15', '15'));

    final spacing = _minLineSpacing(ticks);
    expect(spacing, greaterThanOrEqualTo(3600 - 1e-3));
    for (final tick in ticks.where((tick) => tick.drawLine)) {
      final local = _local(tick.unix);
      expect(local.minute, 0, reason: local.toString());
      expect(local.second, 0, reason: local.toString());
    }
    _expectLabelsSeparated(ticks);
    _expectInside(ticks, _unix(start), _unix(end));
  });

  test('multi-day window draws day lines and not minute ticks', () {
    final start = DateTime(2026, 6, 15);
    final end = DateTime(2026, 6, 18);
    final ticks = _layout(start, end, 800);

    for (final day in [16, 17]) {
      final midnight = _unix(DateTime(2026, 6, day));
      expect(
        ticks.any((tick) => tick.drawLine && (tick.unix - midnight).abs() < 1e-3),
        isTrue,
        reason: 'missing line at June $day',
      );
    }
    expect(_minLineSpacing(ticks), greaterThanOrEqualTo(3600 - 1e-3));
    _expectLabelsSeparated(ticks);
    _expectInside(ticks, _unix(start), _unix(end));
  });

  test('sub-second window can use 100ms lines', () {
    final start = DateTime(2026, 6, 15, 12, 0, 0, 50);
    final end = start.add(const Duration(milliseconds: 500));
    final ticks = _layout(start, end, 800);

    expect(_minLineSpacing(ticks), closeTo(0.1, 0.02));
    _expectLabelsSeparated(ticks);
    _expectInside(ticks, _unix(start), _unix(end));
  });

  test('spring-forward hours stay on local boundaries', () {
    final gap = _findSkippedHour(2026) ?? _findSkippedHour(2027);
    final day = gap?.day ?? DateTime(2026, 6, 15);
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    final ticks = _layout(start, end, _hourStepWidth(end.difference(start)));

    for (final tick in ticks.where((tick) => tick.drawLine)) {
      final local = _local(tick.unix);
      expect(local.minute, 0, reason: local.toString());
      expect(local.second, 0, reason: local.toString());
      expect(local.millisecond, 0, reason: local.toString());
    }
    _expectInside(ticks, _unix(start), _unix(end));

    if (gap == null) return;

    bool hourMarked(int hour) {
      return ticks.any((tick) {
        if (!tick.drawLine) return false;
        final local = _local(tick.unix);
        return local.year == day.year &&
            local.month == day.month &&
            local.day == day.day &&
            local.hour == hour;
      });
    }

    expect(hourMarked(gap.hour), isFalse, reason: 'skipped hour ${gap.hour} was drawn');
    if (_civilHourExists(day, gap.hour - 1)) {
      expect(hourMarked(gap.hour - 1), isTrue);
    }
    if (_civilHourExists(day, gap.hour + 1)) {
      expect(hourMarked(gap.hour + 1), isTrue);
    }
  });

  test('context labels shorten once when the span is narrow', () {
    final minute = DateTime(2026, 6, 15, 15, 6);
    final start = minute.subtract(const Duration(seconds: 8));
    final end = start.add(const Duration(seconds: 90));
    final ticks = _layout(start, end, 600);
    final partial = ticks.where((tick) => !tick.drawLine && tick.hasLabel);
    expect(partial.map((tick) => tick.label), ['3:05']);

    final midnight = DateTime(2026, 6, 15);
    final dayStart = midnight.subtract(const Duration(minutes: 30));
    final dayEnd = midnight.add(const Duration(hours: 20));
    final dayTicks = _layout(dayStart, dayEnd, _hourStepWidth(dayEnd.difference(dayStart)));
    final leading = dayTicks.where((tick) => !tick.drawLine && tick.hasLabel);
    expect(leading.map((tick) => tick.label), ['14']);
    _expectLabelsSeparated(ticks);
    _expectLabelsSeparated(dayTicks);
  });

  test('invalid window yields no ticks', () {
    expect(
      layoutDateTimeAxis(tStart: 10, tEnd: 10, plotWidth: 800, measureLabel: _measure),
      isEmpty,
    );
    expect(
      layoutDateTimeAxis(tStart: 0, tEnd: 60, plotWidth: 0, measureLabel: _measure),
      isEmpty,
    );
  });
}
