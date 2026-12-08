import 'dart:convert';
import 'dart:io';

import 'package:flutter_emotiv_logger/sessions/session_recovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xdf/xdf.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('session_recovery_');
  });

  tearDown(() async {
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  Future<Directory> _session({
    required String status,
    String folderName = 'session_2020-01-01T00-00-00.000',
    bool withPartialCsv = false,
    bool withIncompleteXdf = false,
  }) async {
    final dir = Directory('${tmp.path}/$folderName');
    await dir.create(recursive: true);
    await File('${dir.path}/session.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'deviceName': 'EPOCX',
        'startedAt': '2020-01-01T00:00:00.000',
        'recordingStatus': status,
      }),
    );

    final eeg = File('${dir.path}/eeg.csv');
    if (withPartialCsv) {
      await eeg.writeAsString('wall_ms,mono_us,counter\n1,2,3\npartial-line');
    } else {
      await eeg.writeAsString('wall_ms,mono_us,counter\n1,2,3\n');
    }
    await File('${dir.path}/motion.csv').writeAsString('h\n');
    await File('${dir.path}/cq.csv').writeAsString('h\n');
    await File('${dir.path}/raw.csv').writeAsString('h\n');

    if (withIncompleteXdf) {
      final path = '${dir.path}/recording.xdf';
      final w = XdfWriter(path);
      w.writeStreamHeader(
        1,
        '<?xml version="1.0"?><info>'
        '<name>EEG</name><type>EEG</type>'
        '<channel_count>1</channel_count>'
        '<nominal_srate>10</nominal_srate>'
        '<channel_format>float32</channel_format>'
        '</info>',
      );
      w.writeDataChunkFloat32(
        streamId: 1,
        timestamps: [1.0, 0.0],
        multiplexed: [1.5, 2.5],
        channelCount: 1,
      );
      w.close();
      // Simulate crash: torn bytes after last complete chunk.
      File(path).writeAsBytesSync(
        [...File(path).readAsBytesSync(), 9, 9, 9],
        mode: FileMode.write,
      );
    }

    return dir;
  }

  test('recovers crashed session: CSV tail + XDF footers + status', () async {
    final dir = await _session(
      status: 'recording',
      withPartialCsv: true,
      withIncompleteXdf: true,
    );

    final result = await SessionRecovery.recoverSession(dir.path);
    expect(result, isNotNull);
    expect(result!.repaired, isTrue);
    expect(result.csvLinesTruncated, 1);
    expect(result.xdfTruncated, isTrue);
    expect(result.xdfFootersAppended, 1);

    final eeg = await File('${dir.path}/eeg.csv').readAsString();
    expect(eeg.endsWith('\n'), isTrue);
    expect(eeg.contains('partial-line'), isFalse);

    final xdf = readXdfFile('${dir.path}/recording.xdf');
    expect(xdf.whereTag(XdfChunkTag.streamFooter), isNotEmpty);
    expect(
      chunkXml(xdf.whereTag(XdfChunkTag.streamFooter).single),
      contains('<sample_count>2</sample_count>'),
    );

    final meta = jsonDecode(
      await File('${dir.path}/session.json').readAsString(),
    ) as Map<String, dynamic>;
    expect(meta['recordingStatus'], 'recovered');
    expect(meta['endedAt'], isNotNull);
    expect(meta['recoveryNote'], contains('CSV'));
  });

  test('skips complete sessions', () async {
    final dir = await _session(status: 'complete');
    final result = await SessionRecovery.recoverSession(dir.path);
    expect(result, isNull);
  });

  test('recoverAll finds interrupted folders under base override', () async {
    await _session(
      status: 'recording',
      folderName: 'session_2020-01-01T00-00-00.000',
      withPartialCsv: true,
      withIncompleteXdf: true,
    );
    await _session(
      status: 'complete',
      folderName: 'session_2020-01-02T00-00-00.000',
    );

    final results = await SessionRecovery.recoverAll(
      baseDirectoryOverride: tmp.path,
    );
    expect(results.where((r) => r.repaired), hasLength(1));
    expect(results.single.sessionPath, contains('2020-01-01'));
  });
}
