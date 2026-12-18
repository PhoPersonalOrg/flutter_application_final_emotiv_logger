import 'dart:convert';

import 'package:flutter/services.dart';

/// One EventBoard button from PhoLog's `eventboard_config.json`.
class EventBoardButton {
  const EventBoardButton({
    required this.id,
    required this.row,
    required this.col,
    required this.text,
    required this.eventName,
    required this.colorHex,
    required this.toggleable,
  });

  final String id;
  final int row;
  final int col;
  final String text;
  final String eventName;

  /// `#RRGGBB` as shipped. Empty when the config omitted a color.
  final String colorHex;
  final bool toggleable;

  int get colorValue {
    final hex = colorHex.trim();
    if (hex.length == 7 && hex.startsWith('#')) {
      final parsed = int.tryParse(hex.substring(1), radix: 16);
      if (parsed != null) return 0xFF000000 | parsed;
    }
    return 0xFF2196F3;
  }
}

/// Event board title and buttons.
class EventBoardConfig {
  const EventBoardConfig({required this.title, required this.buttons});

  final String title;
  final List<EventBoardButton> buttons;

  static const assetPath = 'assets/eventboard_config.json';

  static Future<EventBoardConfig> load() async {
    final raw = await rootBundle.loadString(assetPath);
    return parse(raw);
  }

  static EventBoardConfig parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('eventboard config must be an object');
    }
    final root = decoded['eventboard_config'];
    final cfg = root is Map ? root : decoded;
    final title = cfg['title']?.toString() ?? 'Event Board';
    final rawButtons = cfg['buttons'];
    final buttons = <EventBoardButton>[];
    if (rawButtons is List) {
      for (final item in rawButtons) {
        if (item is! Map) continue;
        buttons.add(
          EventBoardButton(
            id: item['id']?.toString() ?? '',
            row: _asInt(item['row'], fallback: 1),
            col: _asInt(item['col'], fallback: 1),
            text: item['text']?.toString() ?? 'Button',
            eventName: item['event_name']?.toString() ?? 'UNKNOWN_EVENT',
            colorHex: item['color']?.toString() ?? '#2196F3',
            toggleable: item['type']?.toString() == 'toggleable',
          ),
        );
      }
    }
    buttons.sort((a, b) {
      final row = a.row.compareTo(b.row);
      if (row != 0) return row;
      return a.col.compareTo(b.col);
    });
    return EventBoardConfig(title: title, buttons: buttons);
  }

  int get rowCount {
    var maxRow = 0;
    for (final button in buttons) {
      if (button.row > maxRow) maxRow = button.row;
    }
    return maxRow;
  }

  int get columnCount {
    var maxCol = 0;
    for (final button in buttons) {
      if (button.col > maxCol) maxCol = button.col;
    }
    return maxCol;
  }

  EventBoardButton? buttonAt(int row, int col) {
    for (final button in buttons) {
      if (button.row == row && button.col == col) return button;
    }
    return null;
  }
}

int _asInt(Object? value, {required int fallback}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}
