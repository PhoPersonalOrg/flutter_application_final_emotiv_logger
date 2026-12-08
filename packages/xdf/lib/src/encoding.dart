import 'dart:convert';
import 'dart:typed_data';

/// Exact Boundary chunk UUID used by LabRecorder / App-LabRecorder.
const List<int> xdfBoundaryUuid = [
  0x43, 0xA5, 0x46, 0xDC, 0xCB, 0xF5, 0x41, 0x0F,
  0xB3, 0x0E, 0xD5, 0x46, 0x73, 0x83, 0xCB, 0xE4,
];

/// XDF file magic (`XDF:`).
const List<int> xdfMagic = [0x58, 0x44, 0x46, 0x3A];

/// Chunk tags (uint16 LE).
abstract final class XdfChunkTag {
  static const int fileHeader = 1;
  static const int streamHeader = 2;
  static const int samples = 3;
  static const int clockOffset = 4;
  static const int boundary = 5;
  static const int streamFooter = 6;
}

/// Encodes a LabRecorder VarLenInt (`write_varlen_int`).
Uint8List encodeVarLenInt(int value) {
  if (value < 0) {
    throw ArgumentError.value(value, 'value', 'must be non-negative');
  }
  if (value < 256) {
    return Uint8List.fromList([1, value]);
  }
  if (value <= 0xFFFFFFFF) {
    final out = Uint8List(5);
    out[0] = 4;
    ByteData.sublistView(out).setUint32(1, value, Endian.little);
    return out;
  }
  final out = Uint8List(9);
  out[0] = 8;
  ByteData.sublistView(out).setUint64(1, value, Endian.little);
  return out;
}

/// Encodes a FixLenInt used for Samples `NumSamples` (`[0x04][uint32 LE]`).
Uint8List encodeFixLenUint32(int value) {
  final out = Uint8List(5);
  out[0] = 4;
  ByteData.sublistView(out).setUint32(1, value, Endian.little);
  return out;
}

/// Encodes one sample timestamp (`0x00` implicit, or `0x08` + float64 LE).
Uint8List encodeTimestamp(double timestamp) {
  if (timestamp == 0.0) {
    return Uint8List.fromList([0]);
  }
  final out = Uint8List(9);
  out[0] = 8;
  ByteData.sublistView(out).setFloat64(1, timestamp, Endian.little);
  return out;
}

/// Appends string channel values (VarLenInt length + UTF-8 bytes) to [builder].
void appendStringSamples(BytesBuilder builder, List<String> values) {
  for (final value in values) {
    final encoded = utf8.encode(value);
    builder.add(encodeVarLenInt(encoded.length));
    builder.add(encoded);
  }
}

/// Formats a float for StreamFooter XML (~16 significant digits like `:.16g`).
String formatXdfFloat(double value) {
  if (value == 0.0) return '0';
  // Prefer shortest unique form with up to 16 significant digits.
  final s = value.toStringAsPrecision(16);
  if (s.contains('e') || s.contains('E')) return s;
  if (!s.contains('.')) return s;
  return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// Builds LabRecorder FileHeader XML (`version` must be `1.0`).
String buildFileHeaderXml({DateTime? datetime}) {
  final dt = datetime ?? DateTime.now();
  final local = dt.toLocal();
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final abs = offset.abs();
  final hh = abs.inHours.toString().padLeft(2, '0');
  final mm = (abs.inMinutes % 60).toString().padLeft(2, '0');
  final stamp =
      '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}T'
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}:'
      '${local.second.toString().padLeft(2, '0')}'
      '$sign$hh$mm';
  return '<?xml version="1.0"?>\n'
      '  <info>\n'
      '    <version>1.0</version>\n'
      '    <datetime>$stamp</datetime>\n'
      '  </info>';
}

/// Builds StreamFooter XML matching live LabRecorder (no `<writer>` element).
String buildStreamFooterXml({
  required double firstTimestamp,
  required double lastTimestamp,
  required int sampleCount,
  List<(double time, double value)> clockOffsets = const [],
}) {
  final buf = StringBuffer()
    ..write('<?xml version="1.0"?><info>')
    ..write(
      '<first_timestamp>${formatXdfFloat(firstTimestamp)}</first_timestamp>',
    )
    ..write(
      '<last_timestamp>${formatXdfFloat(lastTimestamp)}</last_timestamp>',
    )
    ..write('<sample_count>$sampleCount</sample_count>')
    ..write('<clock_offsets>');
  for (final (time, value) in clockOffsets) {
    buf
      ..write('<offset><time>${formatXdfFloat(time)}</time>')
      ..write('<value>${formatXdfFloat(value)}</value></offset>');
  }
  buf.write('</clock_offsets></info>');
  return buf.toString();
}

/// Applies LabRecorder timestamp compression for regular-rate streams.
///
/// When `lastTracked + (1/srate) == ts` (exact float equality), returns `0.0`
/// (implicit). Irregular streams (`nominalSrate == 0`) never compress.
class TimestampCompressor {
  TimestampCompressor({required this.nominalSrate});

  final double nominalSrate;
  double? _lastTracked;

  double? get lastTracked => _lastTracked;

  /// Returns the timestamp to encode (`0.0` for implicit).
  double compress(double timestamp) {
    if (nominalSrate <= 0) {
      if (timestamp != 0.0) _lastTracked = timestamp;
      return timestamp;
    }
    final interval = 1.0 / nominalSrate;
    if (timestamp == 0.0) {
      if (_lastTracked != null) {
        _lastTracked = _lastTracked! + interval;
      }
      return 0.0;
    }
    if (_lastTracked != null) {
      final expected = _lastTracked! + interval;
      if (expected == timestamp) {
        _lastTracked = expected;
        return 0.0;
      }
    }
    _lastTracked = timestamp;
    return timestamp;
  }

  /// Effective timestamp after writing an encoded value (for footer stats).
  double effectiveAfterEncode(double encodedTimestamp) {
    if (encodedTimestamp != 0.0) return encodedTimestamp;
    return _lastTracked ?? 0.0;
  }
}
