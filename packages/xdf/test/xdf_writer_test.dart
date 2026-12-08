import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xdf/xdf.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('xdf_writer_');
  });

  tearDown(() async {
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  test('file begins with XDF: and FileHeader version 1.0', () {
    final path = '${tmp.path}/basic.xdf';
    final w = XdfWriter(
      path,
      fileHeaderDatetime: DateTime.utc(2024, 1, 2, 3, 4, 5),
    );
    w.close();

    final bytes = File(path).readAsBytesSync();
    expect(bytes.sublist(0, 4), xdfMagic);

    final result = readXdfBytes(bytes);
    final headers = result.whereTag(XdfChunkTag.fileHeader).toList();
    expect(headers, hasLength(1));
    final xml = chunkXml(headers.single);
    expect(xml, contains('<version>1.0</version>'));
    expect(xml, contains('<datetime>'));
  });

  test('mirrors C++ test_xdf_writer.cpp numeric + string + offsets', () {
    final path = '${tmp.path}/test.xdf';
    final w = XdfWriter(path);
    const sid = 0x02C0FFEE;
    const footer =
        '<?xml version="1.0"?>'
        '<info>'
        '<first_timestamp>5.1</first_timestamp>'
        '<last_timestamp>5.9</last_timestamp>'
        '<sample_count>9</sample_count>'
        '<clock_offsets>'
        '<offset><time>50979.7660030605</time>'
        '<value>-3.436503902776167e-06</value></offset>'
        '</clock_offsets></info>';

    w.writeStreamHeader(
      0,
      '<?xml version="1.0"?>'
      '<info>'
      '<name>SendDataC</name>'
      '<type>EEG</type>'
      '<channel_count>3</channel_count>'
      '<nominal_srate>10</nominal_srate>'
      '<channel_format>int16</channel_format>'
      '<created_at>50942.723319709003</created_at>'
      '</info>',
    );
    w.writeStreamHeader(
      sid,
      '<?xml version="1.0"?>'
      '<info>'
      '<name>SendDataString</name>'
      '<type>StringMarker</type>'
      '<channel_count>1</channel_count>'
      '<nominal_srate>10</nominal_srate>'
      '<channel_format>string</channel_format>'
      '<created_at>50942.723319709003</created_at>'
      '</info>',
    );
    w.writeBoundaryChunk();

    w.writeDataChunkInt16(
      streamId: 0,
      timestamps: [5.1],
      multiplexed: [0xC0, 0xFF, 0xEE],
      channelCount: 3,
    );
    w.writeDataChunkString(
      streamId: sid,
      timestamps: [5.1],
      samples: [
        [footer],
      ],
      channelCount: 1,
    );

    w.writeDataChunkInt16(
      streamId: 0,
      timestamps: [5.2, 0, 0, 5.5],
      multiplexed: [12, 22, 32, 13, 23, 33, 14, 24, 34, 15, 25, 35],
      channelCount: 3,
    );
    w.writeDataChunkString(
      streamId: sid,
      timestamps: [5.2, 0, 0, 5.5],
      samples: [
        ['Hello'],
        ['World'],
        ['from'],
        ['LSL'],
      ],
      channelCount: 1,
    );

    w.writeDataChunkInt16(
      streamId: 0,
      timestamps: [5.6, 0, 0, 0],
      multiplexed: [12, 22, 32, 13, 23, 33, 14, 24, 34, 15, 25, 35],
      channelCount: 3,
    );
    w.writeDataChunkString(
      streamId: sid,
      timestamps: [5.6, 0, 0, 0],
      samples: [
        ['Hello'],
        ['World'],
        ['from'],
        ['LSL'],
      ],
      channelCount: 1,
    );

    w.writeBoundaryChunk();
    w.writeStreamOffset(0, now: 6, offset: -0.1);
    w.writeStreamOffset(sid, now: 5, offset: -0.2);
    w.writeStreamFooter(0, footer);
    w.writeStreamFooter(sid, footer);
    w.close();

    final result = readXdfFile(path);
    expect(result.whereTag(XdfChunkTag.streamHeader).length, 2);
    expect(result.whereTag(XdfChunkTag.boundary).length, 2);
    expect(result.whereTag(XdfChunkTag.samples).length, 6);
    expect(result.whereTag(XdfChunkTag.clockOffset).length, 2);
    expect(result.whereTag(XdfChunkTag.streamFooter).length, 2);

    for (final b in result.whereTag(XdfChunkTag.boundary)) {
      expect(b.content, xdfBoundaryUuid);
    }

    final offsets = result.whereTag(XdfChunkTag.clockOffset).toList();
    final o0 = ByteData.sublistView(offsets[0].content);
    expect(o0.getFloat64(0, Endian.little), closeTo(6 - (-0.1), 1e-12));
    expect(o0.getFloat64(8, Endian.little), closeTo(-0.1, 1e-12));
    expect(offsets[0].streamId, 0);

    final o1 = ByteData.sublistView(offsets[1].content);
    expect(o1.getFloat64(0, Endian.little), closeTo(5 - (-0.2), 1e-12));
    expect(o1.getFloat64(8, Endian.little), closeTo(-0.2, 1e-12));
    expect(offsets[1].streamId, sid);

    final footers = result.whereTag(XdfChunkTag.streamFooter).toList();
    expect(chunkXml(footers[0]), contains('<sample_count>9</sample_count>'));
    expect(chunkXml(footers[0]), contains('<first_timestamp>5.1</first_timestamp>'));
  });

  test('implicit timestamps expand with nominal_srate', () {
    final path = '${tmp.path}/implicit.xdf';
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
    w.writeDataChunkFloat32(
      streamId: 1,
      timestamps: [1.0, 0.0, 0.0],
      multiplexed: [1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
      channelCount: 2,
    );
    w.close();

    final samples =
        readXdfFile(path).whereTag(XdfChunkTag.samples).single;
    final parsed = parseFloat32Samples(
      samples.content,
      channelCount: 2,
      nominalSrate: 10,
    );
    expect(parsed.timestamps[0], closeTo(1.0, 1e-12));
    expect(parsed.timestamps[1], closeTo(1.1, 1e-12));
    expect(parsed.timestamps[2], closeTo(1.2, 1e-12));
    expect(parsed.values, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
  });

  test('TimestampCompressor uses exact float interval equality', () {
    final c = TimestampCompressor(nominalSrate: 10);
    expect(c.compress(1.0), 1.0);
    expect(c.compress(1.0 + 0.1), 0.0);
    expect(c.compress(1.0 + 0.1 + 0.1), 0.0);
    expect(c.compress(2.0), 2.0);
  });

  test('empty samples emit no chunk', () {
    final path = '${tmp.path}/empty.xdf';
    final w = XdfWriter(path);
    w.writeStreamHeader(1, '<info><channel_count>1</channel_count></info>');
    w.writeDataChunkFloat32(
      streamId: 1,
      timestamps: const [],
      multiplexed: const [],
      channelCount: 1,
    );
    w.close();
    expect(readXdfFile(path).whereTag(XdfChunkTag.samples), isEmpty);
  });

  test('string VarLenInt length prefix for long payload', () {
    final path = '${tmp.path}/string.xdf';
    final long = 'x' * 300;
    final w = XdfWriter(path);
    w.writeStreamHeader(
      1,
      '<?xml version="1.0"?><info><channel_count>1</channel_count>'
      '<channel_format>string</channel_format><nominal_srate>0</nominal_srate></info>',
    );
    w.writeDataChunkString(
      streamId: 1,
      timestamps: [1.0],
      samples: [
        [long],
      ],
      channelCount: 1,
    );
    w.close();

    final content =
        readXdfFile(path).whereTag(XdfChunkTag.samples).single.content;
    // FixLen n_samples=1, then ts 0x08+f64, then VarLenInt length of string
    var offset = 0;
    expect(content[offset], 4); // fixlen width
    offset += 5; // width + uint32
    expect(content[offset], 8); // explicit ts
    offset += 9;
    expect(content[offset], 4); // varlen width for length >= 256
    final len = ByteData.sublistView(content, offset + 1, offset + 5)
        .getUint32(0, Endian.little);
    expect(len, 300);
    offset += 5;
    expect(utf8.decode(content.sublist(offset, offset + 300)), long);
  });

  test('buildStreamFooterXml includes clock offsets', () {
    final xml = buildStreamFooterXml(
      firstTimestamp: 1.5,
      lastTimestamp: 2.5,
      sampleCount: 3,
      clockOffsets: [(10.0, 0.0)],
    );
    expect(xml, contains('<first_timestamp>'));
    expect(xml, contains('<sample_count>3</sample_count>'));
    expect(xml, contains('<clock_offsets>'));
    expect(xml, contains('<offset><time>'));
    expect(xml, isNot(contains('<writer>')));
  });

  test('.xdfz is gzip-wrapped logical XDF', () {
    final path = '${tmp.path}/rec.xdfz';
    final w = XdfWriter(path);
    w.writeStreamHeader(1, '<info><name>A</name></info>');
    w.writeBoundaryChunk();
    w.close();

    final raw = File(path).readAsBytesSync();
    // gzip magic
    expect(raw[0], 0x1f);
    expect(raw[1], 0x8b);

    final result = readXdfFile(path);
    expect(result.whereTag(XdfChunkTag.fileHeader), hasLength(1));
    expect(result.whereTag(XdfChunkTag.streamHeader), hasLength(1));
    expect(result.whereTag(XdfChunkTag.boundary).single.content, xdfBoundaryUuid);
  });

  test('VarLenInt encoding matches LabRecorder', () {
    expect(encodeVarLenInt(0), [1, 0]);
    expect(encodeVarLenInt(255), [1, 255]);
    final mid = encodeVarLenInt(256);
    expect(mid[0], 4);
    expect(ByteData.sublistView(mid).getUint32(1, Endian.little), 256);
  });
}
