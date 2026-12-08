import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xdf/xdf.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('xdf_repair_');
  });

  tearDown(() async {
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  String _writeMidRecording({bool closeClean = false}) {
    final path = '${tmp.path}/mid.xdf';
    final w = XdfWriter(path);
    w.writeStreamHeader(
      1,
      '<?xml version="1.0"?><info>'
      '<name>EEG</name><type>EEG</type>'
      '<channel_count>2</channel_count>'
      '<nominal_srate>10</nominal_srate>'
      '<channel_format>float32</channel_format>'
      '</info>',
    );
    w.writeStreamHeader(
      2,
      '<?xml version="1.0"?><info>'
      '<name>CQ</name><type>Raw</type>'
      '<channel_count>2</channel_count>'
      '<nominal_srate>10</nominal_srate>'
      '<channel_format>float32</channel_format>'
      '</info>',
    );
    w.writeDataChunkFloat32(
      streamId: 1,
      timestamps: [1.0, 0.0, 0.0],
      multiplexed: [1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
      channelCount: 2,
    );
    w.writeDataChunkFloat32(
      streamId: 2,
      timestamps: [1.0, 0.0, 0.0],
      multiplexed: [0.1, 0.2, 0.3, 0.4, 0.5, 0.6],
      channelCount: 2,
    );
    w.writeStreamOffset(1, now: 2.0, offset: 0.0);
    w.writeBoundaryChunk();
    if (closeClean) {
      w.writeStreamFooter(
        1,
        buildStreamFooterXml(
          firstTimestamp: 1.0,
          lastTimestamp: 1.2,
          sampleCount: 3,
        ),
      );
      w.writeStreamFooter(
        2,
        buildStreamFooterXml(
          firstTimestamp: 1.0,
          lastTimestamp: 1.2,
          sampleCount: 3,
        ),
      );
    }
    w.close();
    return path;
  }

  test('softScan stops at truncated tail without throwing', () {
    final path = _writeMidRecording();
    final good = File(path).readAsBytesSync();
    final torn = Uint8List.fromList([...good, 0x04, 0xFF, 0x00]); // garbage
    final scan = softScanXdfBytes(torn);
    expect(scan.truncated, isTrue);
    expect(scan.lastGoodOffset, good.length);
    expect(scan.asReadResult.whereTag(XdfChunkTag.streamHeader).length, 2);
    expect(scan.asReadResult.whereTag(XdfChunkTag.samples).length, 2);
    expect(scan.asReadResult.whereTag(XdfChunkTag.streamFooter), isEmpty);
  });

  test('repairIncompleteXdf truncates garbage and appends footers', () {
    final path = _writeMidRecording();
    final goodLen = File(path).lengthSync();
    File(path).writeAsBytesSync(
      [...File(path).readAsBytesSync(), 1, 2, 3, 4, 5],
      mode: FileMode.write,
    );
    expect(xdfNeedsRepair(path), isTrue);

    final result = repairIncompleteXdf(path);
    expect(result.truncatedTail, isTrue);
    expect(result.appendedFooters, 2);
    expect(result.changed, isTrue);

    final read = readXdfFile(path);
    expect(read.whereTag(XdfChunkTag.streamFooter).length, 2);
    expect(read.whereTag(XdfChunkTag.samples).length, 2);
    expect(File(path).lengthSync(), greaterThan(goodLen));

    final footer1 = chunkXml(
      read.whereTag(XdfChunkTag.streamFooter).firstWhere((c) => c.streamId == 1),
    );
    expect(footer1, contains('<sample_count>3</sample_count>'));
    expect(footer1, contains('<first_timestamp>1</first_timestamp>'));
    expect(xdfNeedsRepair(path), isFalse);
  });

  test('repairIncompleteXdf is idempotent on complete files', () {
    final path = _writeMidRecording(closeClean: true);
    expect(xdfNeedsRepair(path), isFalse);
    final before = File(path).readAsBytesSync();
    final result = repairIncompleteXdf(path);
    expect(result.changed, isFalse);
    expect(result.appendedFooters, 0);
    expect(File(path).readAsBytesSync(), before);
  });

  test('strict readXdfBytes still throws on truncated input', () {
    final path = _writeMidRecording();
    final good = File(path).readAsBytesSync();
    final torn = Uint8List.fromList([...good, 0x04]);
    expect(() => readXdfBytes(torn), throwsA(anything));
  });
}
