import 'dart:math';

import 'emotiv_lsl_outlet_meta.dart';

/// Which PhoLog marker stream a sample belongs to.
enum PhoLogMarkerStream { text, event }

/// StreamInfo identity shared by the LSL outlets and the in-app XDF headers.
class PhoLogOutletMeta {
  PhoLogOutletMeta._();

  static const String manufacturer = 'PhoLogToLabStreamingLayer';
  static const String version = '2.1';
  static const String streamType = 'Markers';
  static const String textName = 'TextLogger';
  static const String eventName = 'EventBoard';
  static const String textSourceId = 'textlogger_001';
  static const String eventSourceId = 'eventboard_001';
  static const String textDescription =
      'TextLogger user entered text logs events';
  static const String eventDescription = 'EventBoard button events';
}

/// LabRecorder-shaped `<info>` XML for the two marker streams.
class PhoLogOutletXml {
  PhoLogOutletXml._();

  static String buildTextInfoXml({
    required String hostname,
    required StreamStartSync sync,
    int? uidSeed,
  }) {
    return _infoXml(
      name: PhoLogOutletMeta.textName,
      sourceId: PhoLogOutletMeta.textSourceId,
      description: PhoLogOutletMeta.textDescription,
      hostname: hostname,
      sync: sync,
      uidSeed: uidSeed,
    );
  }

  static String buildEventInfoXml({
    required String hostname,
    required StreamStartSync sync,
    int? uidSeed,
  }) {
    return _infoXml(
      name: PhoLogOutletMeta.eventName,
      sourceId: PhoLogOutletMeta.eventSourceId,
      description: PhoLogOutletMeta.eventDescription,
      hostname: hostname,
      sync: sync,
      uidSeed: uidSeed,
    );
  }

  static String _infoXml({
    required String name,
    required String sourceId,
    required String description,
    required String hostname,
    required StreamStartSync sync,
    required int? uidSeed,
  }) {
    final uid = _syntheticUid(name, sourceId, uidSeed);
    final createdAt = sync.lslLocalOffsetSeconds;
    return '<?xml version="1.0"?>'
        '<info>'
        '<name>${_esc(name)}</name>'
        '<type>${PhoLogOutletMeta.streamType}</type>'
        '<channel_count>1</channel_count>'
        '<nominal_srate>0</nominal_srate>'
        '<channel_format>string</channel_format>'
        '<source_id>${_esc(sourceId)}</source_id>'
        '<uid>$uid</uid>'
        '<session_id>default</session_id>'
        '<hostname>${_esc(hostname)}</hostname>'
        '<created_at>$createdAt</created_at>'
        '<version>1.0</version>'
        '<desc>'
        '<manufacturer>${PhoLogOutletMeta.manufacturer}</manufacturer>'
        '<version>${PhoLogOutletMeta.version}</version>'
        '<description>${_esc(description)}</description>'
        '<phopylslhelper>'
        '<version>${EmotivLslOutletMeta.phopylslhelperVersion}</version>'
        '<stream_start_datetime>${_esc(sync.datetimeReadable)}</stream_start_datetime>'
        '<stream_start_lsl_local_offset_seconds>${sync.lslLocalOffsetSeconds}</stream_start_lsl_local_offset_seconds>'
        '</phopylslhelper>'
        '</desc>'
        '</info>';
  }

  static String _syntheticUid(String name, String sourceId, int? seed) {
    final material =
        '$name|$sourceId|${seed ?? DateTime.now().microsecondsSinceEpoch}';
    final rnd = Random(material.hashCode);
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

/// Applies PhoLog `desc` children onto an LSL XML description root.
class PhoLogOutletDescApplier {
  PhoLogOutletDescApplier._();

  static void applyText(dynamic root, StreamStartSync sync) {
    _apply(
      root,
      description: PhoLogOutletMeta.textDescription,
      sync: sync,
    );
  }

  static void applyEvent(dynamic root, StreamStartSync sync) {
    _apply(
      root,
      description: PhoLogOutletMeta.eventDescription,
      sync: sync,
    );
  }

  static void _apply(
    dynamic root, {
    required String description,
    required StreamStartSync sync,
  }) {
    root.addChildValue('manufacturer', PhoLogOutletMeta.manufacturer);
    root.addChildValue('version', PhoLogOutletMeta.version);
    root.addChildValue('description', description);
    final pho = root.addChildElement('phopylslhelper');
    pho.addChildValue('version', EmotivLslOutletMeta.phopylslhelperVersion);
    pho.addChildValue('stream_start_datetime', sync.datetimeReadable);
    pho.addChildValue(
      'stream_start_lsl_local_offset_seconds',
      '${sync.lslLocalOffsetSeconds}',
    );
  }
}
