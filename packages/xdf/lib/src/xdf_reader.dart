import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'encoding.dart';

/// Minimal XDF 1.0 structural reader for tests (not a full pyxdf replacement).
class XdfChunk {
  const XdfChunk({
    required this.tag,
    required this.streamId,
    required this.content,
  });

  final int tag;
  final int? streamId;
  final Uint8List content;
}

class XdfReadResult {
  const XdfReadResult({required this.chunks});

  final List<XdfChunk> chunks;

  Iterable<XdfChunk> whereTag(int tag) => chunks.where((c) => c.tag == tag);
}

/// Reads an uncompressed `.xdf` (or gzip `.xdfz`) into chunks.
XdfReadResult readXdfFile(String path) {
  var bytes = File(path).readAsBytesSync();
  if (path.toLowerCase().endsWith('.xdfz')) {
    bytes = Uint8List.fromList(gzip.decode(bytes));
  }
  return readXdfBytes(bytes);
}

XdfReadResult readXdfBytes(Uint8List bytes) {
  if (bytes.length < 4 ||
      bytes[0] != xdfMagic[0] ||
      bytes[1] != xdfMagic[1] ||
      bytes[2] != xdfMagic[2] ||
      bytes[3] != xdfMagic[3]) {
    throw FormatException('Missing XDF: magic');
  }
  var offset = 4;
  final chunks = <XdfChunk>[];
  while (offset < bytes.length) {
    final (len, lenSize) = _readVarLenInt(bytes, offset);
    offset += lenSize;
    if (offset + len > bytes.length) {
      throw FormatException('Truncated chunk at $offset');
    }
    final tag = ByteData.sublistView(bytes, offset, offset + 2)
        .getUint16(0, Endian.little);
    offset += 2;
    var remaining = len - 2;
    int? streamId;
    if (tag == XdfChunkTag.streamHeader ||
        tag == XdfChunkTag.samples ||
        tag == XdfChunkTag.clockOffset ||
        tag == XdfChunkTag.streamFooter) {
      streamId = ByteData.sublistView(bytes, offset, offset + 4)
          .getUint32(0, Endian.little);
      offset += 4;
      remaining -= 4;
    }
    final content = Uint8List.sublistView(bytes, offset, offset + remaining);
    offset += remaining;
    chunks.add(XdfChunk(tag: tag, streamId: streamId, content: content));
  }
  return XdfReadResult(chunks: chunks);
}

(int value, int size) _readVarLenInt(Uint8List bytes, int offset) {
  final width = bytes[offset];
  if (width == 1) {
    return (bytes[offset + 1], 2);
  }
  if (width == 4) {
    final v = ByteData.sublistView(bytes, offset + 1, offset + 5)
        .getUint32(0, Endian.little);
    return (v, 5);
  }
  if (width == 8) {
    final v = ByteData.sublistView(bytes, offset + 1, offset + 9)
        .getUint64(0, Endian.little);
    return (v, 9);
  }
  throw FormatException('Bad VarLenInt width $width at $offset');
}

/// Parses Samples content into timestamps + multiplexed numeric values.
({List<double> timestamps, List<double> values}) parseFloat32Samples(
  Uint8List content, {
  required int channelCount,
  required double nominalSrate,
}) {
  var offset = 0;
  final (nSamples, nSize) = _readVarLenInt(content, offset);
  // FixLen is same encoding as VarLen for width byte
  offset += nSize;
  final timestamps = <double>[];
  final values = <double>[];
  double? lastTs;
  final interval = nominalSrate > 0 ? 1.0 / nominalSrate : 0.0;

  for (var i = 0; i < nSamples; i++) {
    final tsBytes = content[offset];
    offset += 1;
    double ts;
    if (tsBytes == 0) {
      if (lastTs == null) {
        throw FormatException('Implicit timestamp without prior stamp');
      }
      ts = lastTs + interval;
    } else if (tsBytes == 8) {
      ts = ByteData.sublistView(content, offset, offset + 8)
          .getFloat64(0, Endian.little);
      offset += 8;
    } else {
      throw FormatException('Bad TimeStampBytes $tsBytes');
    }
    lastTs = ts;
    timestamps.add(ts);
    for (var c = 0; c < channelCount; c++) {
      values.add(
        ByteData.sublistView(content, offset, offset + 4)
            .getFloat32(0, Endian.little),
      );
      offset += 4;
    }
  }
  return (timestamps: timestamps, values: values);
}

String chunkXml(XdfChunk chunk) => utf8.decode(chunk.content);
