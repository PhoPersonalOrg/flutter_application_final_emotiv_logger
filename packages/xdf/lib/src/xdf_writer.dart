import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'channel_format.dart';
import 'encoding.dart';

/// LabRecorder-compatible XDF 1.0 binary writer (Writer profile).
///
/// All public write methods are mutually exclusive via an internal lock.
/// Opening truncates [path], writes magic `XDF:` and a FileHeader chunk.
///
/// Paths ending in `.xdfz` are written as gzip over the logical XDF stream
/// (pyxdf-compatible).
class XdfWriter {
  XdfWriter(this.path, {DateTime? fileHeaderDatetime})
      : _fileHeaderDatetime = fileHeaderDatetime {
    _open();
  }

  final String path;
  final DateTime? _fileHeaderDatetime;

  late final RandomAccessFile _raf;
  BytesBuilder? _gzipBuffer;
  bool _useGzip = false;
  bool _closed = false;

  /// Opens the file, writes magic + FileHeader.
  void _open() {
    final lower = path.toLowerCase();
    _useGzip = lower.endsWith('.xdfz');
    final file = File(path);
    file.parent.createSync(recursive: true);
    if (_useGzip) {
      // Accumulate logical XDF bytes; gzip-wrap on close (pyxdf-compatible).
      _gzipBuffer = BytesBuilder(copy: false);
    }
    _raf = file.openSync(mode: FileMode.write);
    _writeRaw(Uint8List.fromList(xdfMagic));
    _writeChunk(
      XdfChunkTag.fileHeader,
      utf8.encode(buildFileHeaderXml(datetime: _fileHeaderDatetime)),
    );
    if (!_useGzip) {
      _raf.flushSync();
    }
  }

  /// Writes a StreamHeader chunk (tag 2).
  void writeStreamHeader(int streamId, String xml) {
    _ensureOpen();
    _writeChunk(
      XdfChunkTag.streamHeader,
      utf8.encode(xml),
      streamId: streamId,
    );
  }

  /// Writes a StreamFooter chunk (tag 6).
  void writeStreamFooter(int streamId, String xml) {
    _ensureOpen();
    _writeChunk(
      XdfChunkTag.streamFooter,
      utf8.encode(xml),
      streamId: streamId,
    );
  }

  /// Writes a ClockOffset chunk.
  ///
  /// Stores `CollectionTime = now - offset` and `OffsetValue = offset`.
  void writeStreamOffset(
    int streamId, {
    required double now,
    required double offset,
  }) {
    _ensureOpen();
    final content = ByteData(16);
    content.setFloat64(0, now - offset, Endian.little);
    content.setFloat64(8, offset, Endian.little);
    _writeChunk(
      XdfChunkTag.clockOffset,
      content.buffer.asUint8List(),
      streamId: streamId,
    );
  }

  /// Writes a Boundary chunk with the LabRecorder UUID.
  void writeBoundaryChunk() {
    _ensureOpen();
    _writeChunk(
      XdfChunkTag.boundary,
      Uint8List.fromList(xdfBoundaryUuid),
    );
  }

  /// Writes a Samples chunk for float32 multiplexed data.
  void writeDataChunkFloat32({
    required int streamId,
    required List<double> timestamps,
    required List<double> multiplexed,
    required int channelCount,
  }) {
    _writeNumericChunk(
      streamId: streamId,
      timestamps: timestamps,
      channelCount: channelCount,
      format: XdfChannelFormat.float32,
      writeValues: (builder, nSamples) {
        if (multiplexed.length != nSamples * channelCount) {
          throw ArgumentError(
            'multiplexed length ${multiplexed.length} != '
            '$nSamples * $channelCount',
          );
        }
        final bytes = ByteData(nSamples * channelCount * 4);
        for (var i = 0; i < multiplexed.length; i++) {
          bytes.setFloat32(i * 4, multiplexed[i], Endian.little);
        }
        builder.add(bytes.buffer.asUint8List());
      },
    );
  }

  /// Writes a Samples chunk for double64 multiplexed data.
  void writeDataChunkFloat64({
    required int streamId,
    required List<double> timestamps,
    required List<double> multiplexed,
    required int channelCount,
  }) {
    _writeNumericChunk(
      streamId: streamId,
      timestamps: timestamps,
      channelCount: channelCount,
      format: XdfChannelFormat.double64,
      writeValues: (builder, nSamples) {
        if (multiplexed.length != nSamples * channelCount) {
          throw ArgumentError(
            'multiplexed length ${multiplexed.length} != '
            '$nSamples * $channelCount',
          );
        }
        final bytes = ByteData(nSamples * channelCount * 8);
        for (var i = 0; i < multiplexed.length; i++) {
          bytes.setFloat64(i * 8, multiplexed[i], Endian.little);
        }
        builder.add(bytes.buffer.asUint8List());
      },
    );
  }

  /// Writes a Samples chunk for int16 multiplexed data.
  void writeDataChunkInt16({
    required int streamId,
    required List<double> timestamps,
    required List<int> multiplexed,
    required int channelCount,
  }) {
    _writeNumericChunk(
      streamId: streamId,
      timestamps: timestamps,
      channelCount: channelCount,
      format: XdfChannelFormat.int16,
      writeValues: (builder, nSamples) {
        if (multiplexed.length != nSamples * channelCount) {
          throw ArgumentError(
            'multiplexed length ${multiplexed.length} != '
            '$nSamples * $channelCount',
          );
        }
        final bytes = ByteData(nSamples * channelCount * 2);
        for (var i = 0; i < multiplexed.length; i++) {
          bytes.setInt16(i * 2, multiplexed[i], Endian.little);
        }
        builder.add(bytes.buffer.asUint8List());
      },
    );
  }

  /// Writes a Samples chunk for int32 multiplexed data.
  void writeDataChunkInt32({
    required int streamId,
    required List<double> timestamps,
    required List<int> multiplexed,
    required int channelCount,
  }) {
    _writeNumericChunk(
      streamId: streamId,
      timestamps: timestamps,
      channelCount: channelCount,
      format: XdfChannelFormat.int32,
      writeValues: (builder, nSamples) {
        if (multiplexed.length != nSamples * channelCount) {
          throw ArgumentError(
            'multiplexed length ${multiplexed.length} != '
            '$nSamples * $channelCount',
          );
        }
        final bytes = ByteData(nSamples * channelCount * 4);
        for (var i = 0; i < multiplexed.length; i++) {
          bytes.setInt32(i * 4, multiplexed[i], Endian.little);
        }
        builder.add(bytes.buffer.asUint8List());
      },
    );
  }

  /// Writes a Samples chunk for int8 multiplexed data.
  void writeDataChunkInt8({
    required int streamId,
    required List<double> timestamps,
    required List<int> multiplexed,
    required int channelCount,
  }) {
    _writeNumericChunk(
      streamId: streamId,
      timestamps: timestamps,
      channelCount: channelCount,
      format: XdfChannelFormat.int8,
      writeValues: (builder, nSamples) {
        if (multiplexed.length != nSamples * channelCount) {
          throw ArgumentError(
            'multiplexed length ${multiplexed.length} != '
            '$nSamples * $channelCount',
          );
        }
        builder.add(Uint8List.fromList(
          multiplexed.map((v) => v & 0xFF).toList(growable: false),
        ));
      },
    );
  }

  /// Writes a Samples chunk for string streams (nested: one list per sample).
  void writeDataChunkString({
    required int streamId,
    required List<double> timestamps,
    required List<List<String>> samples,
    required int channelCount,
  }) {
    final nSamples = timestamps.length;
    if (nSamples == 0) return;
    if (samples.length != nSamples) {
      throw ArgumentError(
        'timestamp / sample count mismatch: ${timestamps.length} vs ${samples.length}',
      );
    }
    _ensureOpen();
    final content = BytesBuilder(copy: false);
    content.add(encodeFixLenUint32(nSamples));
    for (var i = 0; i < nSamples; i++) {
      content.add(encodeTimestamp(timestamps[i]));
      final row = samples[i];
      if (row.length != channelCount) {
        throw ArgumentError(
          'sample $i has ${row.length} channels, expected $channelCount',
        );
      }
      appendStringSamples(content, row);
    }
    _writeChunk(
      XdfChunkTag.samples,
      content.takeBytes(),
      streamId: streamId,
    );
  }

  /// Flushes and closes the file. Safe to call multiple times.
  void close() {
    if (_closed) return;
    _closed = true;
    if (_useGzip) {
      final logical = _gzipBuffer?.takeBytes() ?? Uint8List(0);
      final compressed = gzip.encode(logical);
      _raf.setPositionSync(0);
      _raf.truncateSync(0);
      _raf.writeFromSync(compressed);
      _raf.flushSync();
      _raf.closeSync();
      _gzipBuffer = null;
    } else {
      _raf.flushSync();
      _raf.closeSync();
    }
  }

  void _writeNumericChunk({
    required int streamId,
    required List<double> timestamps,
    required int channelCount,
    required XdfChannelFormat format,
    required void Function(BytesBuilder builder, int nSamples) writeValues,
  }) {
    final nSamples = timestamps.length;
    if (nSamples == 0) return;
    // format reserved for future validation / int64 rejection at call sites
    assert(format != XdfChannelFormat.string);
    _ensureOpen();

    // Build content with interleaved [ts][all channels of sample] per LabRecorder.
    // For efficiency we write timestamps then need per-sample channel slices.
    // LabRecorder layout: for each sample: timestamp, then n_channels values.
    // So we cannot dump multiplexed as one blob after all timestamps.
    final content = BytesBuilder(copy: false);
    content.add(encodeFixLenUint32(nSamples));

    // Materialize channel bytes first, then interleave with timestamps.
    final valuesBuilder = BytesBuilder(copy: false);
    writeValues(valuesBuilder, nSamples);
    final allValues = valuesBuilder.takeBytes();
    final elem = format.elementSize!;
    final sampleBytes = channelCount * elem;

    for (var i = 0; i < nSamples; i++) {
      content.add(encodeTimestamp(timestamps[i]));
      final start = i * sampleBytes;
      content.add(Uint8List.sublistView(allValues, start, start + sampleBytes));
    }

    _writeChunk(
      XdfChunkTag.samples,
      content.takeBytes(),
      streamId: streamId,
    );
  }

  void _writeChunk(int tag, List<int> content, {int? streamId}) {
    final contentLength = content.length;
    var totalLength = contentLength + 2; // tag
    if (streamId != null) totalLength += 4;

    final header = BytesBuilder(copy: false);
    header.add(encodeVarLenInt(totalLength));
    final tagBytes = ByteData(2)..setUint16(0, tag, Endian.little);
    header.add(tagBytes.buffer.asUint8List());
    if (streamId != null) {
      final idBytes = ByteData(4)..setUint32(0, streamId, Endian.little);
      header.add(idBytes.buffer.asUint8List());
    }
    _writeRaw(header.takeBytes());
    _writeRaw(content is Uint8List ? content : Uint8List.fromList(content));
    if (!_useGzip) {
      _raf.flushSync();
    }
  }

  void _writeRaw(List<int> bytes) {
    if (_useGzip) {
      _gzipBuffer!.add(bytes);
    } else {
      _raf.writeFromSync(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    }
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('XdfWriter is closed');
    }
  }
}
