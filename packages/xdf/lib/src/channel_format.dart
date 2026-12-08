/// XDF / LSL channel formats supported by [XdfWriter].
enum XdfChannelFormat {
  int8,
  int16,
  int32,
  float32,
  double64,
  string;

  /// Wire name used in StreamHeader `<channel_format>`.
  String get wireName => switch (this) {
        XdfChannelFormat.int8 => 'int8',
        XdfChannelFormat.int16 => 'int16',
        XdfChannelFormat.int32 => 'int32',
        XdfChannelFormat.float32 => 'float32',
        XdfChannelFormat.double64 => 'double64',
        XdfChannelFormat.string => 'string',
      };

  /// Element size in bytes for numeric formats; `null` for [string].
  int? get elementSize => switch (this) {
        XdfChannelFormat.int8 => 1,
        XdfChannelFormat.int16 => 2,
        XdfChannelFormat.int32 => 4,
        XdfChannelFormat.float32 => 4,
        XdfChannelFormat.double64 => 8,
        XdfChannelFormat.string => null,
      };

  /// LabRecorder MUST NOT write Samples for `int64`.
  static const rejectedFormats = {'int64'};

  static XdfChannelFormat? tryParse(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'int8' => XdfChannelFormat.int8,
      'int16' => XdfChannelFormat.int16,
      'int32' => XdfChannelFormat.int32,
      'float32' => XdfChannelFormat.float32,
      'double64' || 'float64' => XdfChannelFormat.double64,
      'string' => XdfChannelFormat.string,
      _ => null,
    };
  }
}
