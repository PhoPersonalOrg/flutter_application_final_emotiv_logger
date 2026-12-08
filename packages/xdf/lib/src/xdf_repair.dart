import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'channel_format.dart';
import 'encoding.dart';
import 'xdf_reader.dart';

/// Soft-EOF scan of an uncompressed XDF byte stream.
///
/// Stops at the first truncated or invalid chunk instead of throwing, so a
/// crashed mid-write file can be truncated to [lastGoodOffset] and repaired.
class XdfSoftScanResult {
  const XdfSoftScanResult({
    required this.chunks,
    required this.lastGoodOffset,
    required this.fileLength,
    required this.truncated,
  });

  final List<XdfChunk> chunks;

  /// Byte offset after the last complete chunk (includes the 4-byte magic).
  final int lastGoodOffset;
  final int fileLength;
  final bool truncated;

  XdfReadResult get asReadResult => XdfReadResult(chunks: chunks);
}

/// Outcome of [repairIncompleteXdf].
class XdfRepairResult {
  const XdfRepairResult({
    required this.path,
    required this.truncatedTail,
    required this.appendedFooters,
    required this.changed,
  });

  final String path;
  final bool truncatedTail;
  final int appendedFooters;
  final bool changed;
}

/// Soft-EOF scan of [bytes]. Throws only on missing `XDF:` magic.
XdfSoftScanResult softScanXdfBytes(Uint8List bytes) {
  if (bytes.length < 4 ||
      bytes[0] != xdfMagic[0] ||
      bytes[1] != xdfMagic[1] ||
      bytes[2] != xdfMagic[2] ||
      bytes[3] != xdfMagic[3]) {
    throw FormatException('Missing XDF: magic');
  }

  var offset = 4;
  final chunks = <XdfChunk>[];
  var lastGood = 4;
  var truncated = false;

  while (offset < bytes.length) {
    final chunkStart = offset;
    final lenParsed = _tryReadVarLenInt(bytes, offset);
    if (lenParsed == null) {
      truncated = true;
      break;
    }
    final (len, lenSize) = lenParsed;
    offset += lenSize;
    if (offset + len > bytes.length || len < 2) {
      truncated = true;
      break;
    }

    final tag = ByteData.sublistView(bytes, offset, offset + 2)
        .getUint16(0, Endian.little);
    offset += 2;
    var remaining = len - 2;
    int? streamId;
    final needsStreamId = tag == XdfChunkTag.streamHeader ||
        tag == XdfChunkTag.samples ||
        tag == XdfChunkTag.clockOffset ||
        tag == XdfChunkTag.streamFooter;
    if (needsStreamId) {
      if (remaining < 4) {
        truncated = true;
        offset = chunkStart;
        break;
      }
      streamId = ByteData.sublistView(bytes, offset, offset + 4)
          .getUint32(0, Endian.little);
      offset += 4;
      remaining -= 4;
    }
    final content = Uint8List.fromList(
      Uint8List.sublistView(bytes, offset, offset + remaining),
    );
    offset += remaining;
    chunks.add(XdfChunk(tag: tag, streamId: streamId, content: content));
    lastGood = offset;
  }

  if (offset < bytes.length) {
    truncated = true;
  }

  return XdfSoftScanResult(
    chunks: chunks,
    lastGoodOffset: lastGood,
    fileLength: bytes.length,
    truncated: truncated,
  );
}

/// Soft-EOF scan of an on-disk `.xdf` (not `.xdfz`).
XdfSoftScanResult softScanXdfFile(String path) {
  final bytes = File(path).readAsBytesSync();
  return softScanXdfBytes(bytes);
}

/// Truncates a torn tail and appends missing StreamFooters when needed.
///
/// Idempotent for already-complete files (headers present and every stream
/// already has a footer): returns [XdfRepairResult.changed] == false.
XdfRepairResult repairIncompleteXdf(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError('XDF not found: $path');
  }
  if (path.toLowerCase().endsWith('.xdfz')) {
    throw UnsupportedError(
      'repairIncompleteXdf does not support .xdfz (live capture must use .xdf)',
    );
  }

  final bytes = file.readAsBytesSync();
  final scan = softScanXdfBytes(bytes);

  var truncatedTail = false;
  if (scan.truncated && scan.lastGoodOffset < scan.fileLength) {
    final raf = file.openSync(mode: FileMode.write);
    try {
      raf.writeFromSync(bytes, 0, scan.lastGoodOffset);
      raf.truncateSync(scan.lastGoodOffset);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    truncatedTail = true;
  }

  final repairedBytes = truncatedTail
      ? file.readAsBytesSync()
      : Uint8List.sublistView(bytes, 0, scan.lastGoodOffset);
  final chunks = softScanXdfBytes(repairedBytes).chunks;

  final headerIds = <int>{};
  final footerIds = <int>{};
  for (final c in chunks) {
    if (c.tag == XdfChunkTag.streamHeader && c.streamId != null) {
      headerIds.add(c.streamId!);
    }
    if (c.tag == XdfChunkTag.streamFooter && c.streamId != null) {
      footerIds.add(c.streamId!);
    }
  }

  final missing = headerIds.difference(footerIds).toList()..sort();
  if (missing.isEmpty) {
    return XdfRepairResult(
      path: path,
      truncatedTail: truncatedTail,
      appendedFooters: 0,
      changed: truncatedTail,
    );
  }

  final streamMeta = <int, _StreamMeta>{};
  for (final c in chunks) {
    if (c.tag != XdfChunkTag.streamHeader || c.streamId == null) continue;
    streamMeta[c.streamId!] = _StreamMeta.parse(chunkXml(c));
  }

  final stats = <int, _StreamStats>{
    for (final id in missing) id: _StreamStats(),
  };

  for (final c in chunks) {
    final id = c.streamId;
    if (id == null || !stats.containsKey(id)) continue;

    if (c.tag == XdfChunkTag.clockOffset && c.content.length >= 16) {
      final bd = ByteData.sublistView(c.content);
      final collection = bd.getFloat64(0, Endian.little);
      final offsetValue = bd.getFloat64(8, Endian.little);
      stats[id]!.offsets.add((collection, offsetValue));
      continue;
    }

    if (c.tag != XdfChunkTag.samples) continue;
    final meta = streamMeta[id];
    if (meta == null) continue;
    final sampleStats = _sampleChunkStats(c.content, meta);
    if (sampleStats == null) continue;
    final s = stats[id]!;
    s.sampleCount += sampleStats.count;
    s.firstTimestamp ??= sampleStats.first;
    if (sampleStats.last != null) {
      s.lastTimestamp = sampleStats.last;
    }
  }

  final raf = file.openSync(mode: FileMode.append);
  try {
    for (final id in missing) {
      final s = stats[id]!;
      final xml = buildStreamFooterXml(
        firstTimestamp: s.firstTimestamp ?? 0,
        lastTimestamp: s.lastTimestamp ?? s.firstTimestamp ?? 0,
        sampleCount: s.sampleCount,
        clockOffsets: List.of(s.offsets),
      );
      _appendChunk(
        raf,
        tag: XdfChunkTag.streamFooter,
        content: utf8.encode(xml),
        streamId: id,
      );
    }
    raf.flushSync();
  } finally {
    raf.closeSync();
  }

  return XdfRepairResult(
    path: path,
    truncatedTail: truncatedTail,
    appendedFooters: missing.length,
    changed: true,
  );
}

/// Returns true when [path] looks like a mid-crash recording (has headers,
/// missing at least one StreamFooter). Soft-scans so a torn tail does not throw.
bool xdfNeedsRepair(String path) {
  if (!File(path).existsSync()) return false;
  if (path.toLowerCase().endsWith('.xdfz')) return false;
  try {
    final scan = softScanXdfFile(path);
    final headerIds = <int>{};
    final footerIds = <int>{};
    for (final c in scan.chunks) {
      if (c.tag == XdfChunkTag.streamHeader && c.streamId != null) {
        headerIds.add(c.streamId!);
      }
      if (c.tag == XdfChunkTag.streamFooter && c.streamId != null) {
        footerIds.add(c.streamId!);
      }
    }
    if (headerIds.isEmpty) return false;
    return headerIds.difference(footerIds).isNotEmpty || scan.truncated;
  } catch (_) {
    return false;
  }
}

(int value, int size)? _tryReadVarLenInt(Uint8List bytes, int offset) {
  if (offset >= bytes.length) return null;
  final width = bytes[offset];
  if (width == 1) {
    if (offset + 1 >= bytes.length) return null;
    return (bytes[offset + 1], 2);
  }
  if (width == 4) {
    if (offset + 4 >= bytes.length) return null;
    final v = ByteData.sublistView(bytes, offset + 1, offset + 5)
        .getUint32(0, Endian.little);
    return (v, 5);
  }
  if (width == 8) {
    if (offset + 8 >= bytes.length) return null;
    final v = ByteData.sublistView(bytes, offset + 1, offset + 9)
        .getUint64(0, Endian.little);
    return (v, 9);
  }
  // Invalid width mid-file: treat as torn/corrupt tail for salvage.
  return null;
}

void _appendChunk(
  RandomAccessFile raf, {
  required int tag,
  required List<int> content,
  required int streamId,
}) {
  final contentLength = content.length;
  final totalLength = contentLength + 2 + 4;
  final header = BytesBuilder(copy: false);
  header.add(encodeVarLenInt(totalLength));
  final tagBytes = ByteData(2)..setUint16(0, tag, Endian.little);
  header.add(tagBytes.buffer.asUint8List());
  final idBytes = ByteData(4)..setUint32(0, streamId, Endian.little);
  header.add(idBytes.buffer.asUint8List());
  raf.writeFromSync(header.takeBytes());
  raf.writeFromSync(
    content is Uint8List ? content : Uint8List.fromList(content),
  );
}

class _StreamMeta {
  const _StreamMeta({
    required this.channelCount,
    required this.nominalSrate,
    required this.format,
  });

  final int channelCount;
  final double nominalSrate;
  final XdfChannelFormat format;

  static _StreamMeta parse(String xml) {
    int readInt(String tag, int fallback) {
      final m = RegExp('<$tag>([^<]+)</$tag>').firstMatch(xml);
      if (m == null) return fallback;
      return int.tryParse(m.group(1)!.trim()) ?? fallback;
    }

    double readDouble(String tag, double fallback) {
      final m = RegExp('<$tag>([^<]+)</$tag>').firstMatch(xml);
      if (m == null) return fallback;
      return double.tryParse(m.group(1)!.trim()) ?? fallback;
    }

    String readString(String tag, String fallback) {
      final m = RegExp('<$tag>([^<]+)</$tag>').firstMatch(xml);
      return m?.group(1)?.trim() ?? fallback;
    }

    final format =
        XdfChannelFormat.tryParse(readString('channel_format', 'float32')) ??
            XdfChannelFormat.float32;
    return _StreamMeta(
      channelCount: readInt('channel_count', 1),
      nominalSrate: readDouble('nominal_srate', 0),
      format: format,
    );
  }
}

class _StreamStats {
  double? firstTimestamp;
  double? lastTimestamp;
  int sampleCount = 0;
  final offsets = <(double, double)>[];
}

class _SampleChunkStats {
  const _SampleChunkStats({
    required this.count,
    required this.first,
    required this.last,
  });

  final int count;
  final double? first;
  final double? last;
}

_SampleChunkStats? _sampleChunkStats(Uint8List content, _StreamMeta meta) {
  var offset = 0;
  final nParsed = _tryReadVarLenInt(content, offset);
  if (nParsed == null) return null;
  final (nSamples, nSize) = nParsed;
  offset += nSize;
  if (nSamples <= 0) {
    return const _SampleChunkStats(count: 0, first: null, last: null);
  }

  final interval = meta.nominalSrate > 0 ? 1.0 / meta.nominalSrate : 0.0;
  double? first;
  double? last;
  double? lastTs;

  try {
    for (var i = 0; i < nSamples; i++) {
      if (offset >= content.length) return null;
      final tsBytes = content[offset];
      offset += 1;
      double ts;
      if (tsBytes == 0) {
        if (lastTs == null) return null;
        ts = lastTs + interval;
      } else if (tsBytes == 8) {
        if (offset + 8 > content.length) return null;
        ts = ByteData.sublistView(content, offset, offset + 8)
            .getFloat64(0, Endian.little);
        offset += 8;
      } else {
        return null;
      }
      lastTs = ts;
      first ??= ts;
      last = ts;

      if (meta.format == XdfChannelFormat.string) {
        for (var c = 0; c < meta.channelCount; c++) {
          final lenParsed = _tryReadVarLenInt(content, offset);
          if (lenParsed == null) return null;
          final (strLen, strSize) = lenParsed;
          offset += strSize + strLen;
          if (offset > content.length) return null;
        }
      } else {
        final elem = meta.format.elementSize!;
        final sampleBytes = meta.channelCount * elem;
        offset += sampleBytes;
        if (offset > content.length) return null;
      }
    }
  } catch (_) {
    return null;
  }

  return _SampleChunkStats(count: nSamples, first: first, last: last);
}
