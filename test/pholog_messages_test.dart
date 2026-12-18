import 'dart:io';

import 'package:flutter_emotiv_logger/pholog/eventboard_config.dart';
import 'package:flutter_emotiv_logger/pholog/pholog_messages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseTimeOffset matches PhoLog units', () {
    expect(parseTimeOffset(null), 0);
    expect(parseTimeOffset(''), 0);
    expect(parseTimeOffset('  '), 0);
    expect(parseTimeOffset('5'), 5);
    expect(parseTimeOffset('5s'), 5);
    expect(parseTimeOffset('1.5s'), 1.5);
    expect(parseTimeOffset('2m'), 120);
    expect(parseTimeOffset('1h'), 3600);
    expect(parseTimeOffset('5ms'), 0);
    expect(parseTimeOffset('nope'), 0);
  });

  test('instantaneous event payload applies offset only inside the string', () {
    final now = DateTime(2026, 12, 17, 10, 0, 0);
    final parts = buildEventLog(
      eventName: 'TASK_START',
      buttonText: 'Start Task',
      now: now,
      offsetText: '5s',
      toggleOn: null,
    );
    expect(parts.eventTime, DateTime(2026, 12, 17, 9, 59, 55));
    expect(parts.payload, 'TASK_START|Start Task|2026-12-17T09:59:55');
    expect(
      parts.displayMessage,
      'EventBoard: Start Task (TASK_START) [offset: -5s]',
    );
  });

  test('toggle payload uses _START/_END and TOGGLE:True/False', () {
    final now = DateTime(2026, 12, 17, 10, 0, 0, 1);
    final on = buildEventLog(
      eventName: 'FOCUS_MODE',
      buttonText: 'Focus Mode',
      now: now,
      offsetText: '',
      toggleOn: true,
    );
    expect(
      on.payload,
      'FOCUS_MODE_START|Focus Mode|2026-12-17T10:00:00.001000|TOGGLE:True',
    );
    expect(on.displayMessage, 'EventBoard: Focus Mode ON (FOCUS_MODE_START)');

    final off = buildEventLog(
      eventName: 'FOCUS_MODE',
      buttonText: 'Focus Mode',
      now: now,
      offsetText: '0s',
      toggleOn: false,
    );
    expect(off.payload, contains('|TOGGLE:False'));
    expect(off.payload, startsWith('FOCUS_MODE_END|'));
    expect(off.displayMessage, contains('OFF'));
    expect(off.displayMessage, isNot(contains('offset')));
  });

  test('events timestamp is 12-hour with microseconds', () {
    final stamp = formatEventsTimestamp(DateTime(2026, 1, 3, 15, 5, 9, 10, 20));
    expect(stamp, '2026-01-03 03:05:09.010020 PM');
    expect(
      formatLiveLogTimestamp(DateTime(2026, 1, 3, 15, 5, 9)),
      '2026-01-03 15:05:09',
    );
  });

  test('csvField quotes commas and embedded quotes', () {
    expect(csvField('plain'), 'plain');
    expect(csvField('hello, "note"'), '"hello, ""note"""');
  });

  test('bundled event board keeps PhoLog names and toggle types', () {
    final config = EventBoardConfig.parse(
      File('assets/eventboard_config.json').readAsStringSync(),
    );
    expect(config.title, 'Event Board');
    expect(config.buttons, hasLength(15));
    expect(config.buttons.first.eventName, 'TASK_START');
    expect(config.buttons.first.toggleable, isFalse);
    final focus = config.buttons.singleWhere((b) => b.eventName == 'FOCUS_MODE');
    expect(focus.toggleable, isTrue);
    expect(focus.text, 'Focus Mode');
    expect(config.buttonAt(3, 5)?.eventName, 'DOSE_AMPH_30mg');
  });
}
