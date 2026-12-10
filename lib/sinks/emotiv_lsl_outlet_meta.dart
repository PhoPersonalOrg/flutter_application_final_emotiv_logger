import 'dart:math';
import 'dart:typed_data';

import '../decode/crypto_codec.dart';
import '../decode/headset_config.dart';
import '../domain/samples.dart';

/// Constants matching emotiv-lsl / phopylslhelper outlet StreamInfo.desc.
class EmotivLslOutletMeta {
  EmotivLslOutletMeta._();

  static const String manufacturer = 'emotiv_lsl';
  static const String appVersion = '0.1.4';
  static const String description =
      "Logged by the open-source tool 'emotiv_lsl' to record raw data from Emotiv headsets.";
  static const String phopylslhelperVersion = '1.0.3';
  static const String deviceName = 'Emotiv Epoc X';
  static const int keyModel = 8;

  static const String motionStreamType = 'SIGNAL';

  static const String adcScaleNote =
      'Mode-7 16-bit default: sample_uV = LE16_word / 7.8 '
      '(14-bit uses /1.95). CyKit convertEPOC_PLUS ≈ LE16/7.8.';
  static const String eegLayout =
      'Epoc X USB 32B encrypted Mode-7 (type 0x10): LE16 + word remap; word7 is CQ/Battery';
  static const String cqNote =
      'Mode-7 continuous per-electrode CQ demux: slot = counter % (eeg_rate // 2), '
      'norm = (word7 * 0.25) / scale[slot], continuous score '
      '(0->0, 0.2->1, 0.7->2, 1.7->3, >1.7->3+(norm-1.7))';

  static const double adcDiv16Bit = 7.8;
  static const double adcDiv14Bit = 1.95;

  /// Python `readable_dt_str`: UTC `%Y-%m-%d %I:%M:%S %p`.
  static String readableDtStr(DateTime dt) {
    final utc = dt.toUtc();
    final hour12 = utc.hour % 12 == 0 ? 12 : utc.hour % 12;
    final ampm = utc.hour >= 12 ? 'PM' : 'AM';
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${utc.year}-${p2(utc.month)}-${p2(utc.day)} '
        '${p2(hour12)}:${p2(utc.minute)}:${p2(utc.second)} $ampm';
  }

  /// `Emotiv Epoc X_8_<keyhex>` matching `EmotivEpocX.get_lsl_source_id`.
  static String lslSourceId(Uint8List keyBytes) {
    final hex = keyBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${deviceName}_${keyModel}_$hex';
  }

  static double adcDivForResolution(int eegResolutionBits) =>
      eegResolutionBits >= 16 ? adcDiv16Bit : adcDiv14Bit;

  static String motionLayout(HeadbandPosition headband) =>
      'Epoc X USB 32B encrypted type 0x20 (20B BE int16 + 12B pad): '
      'Q/ACC/MAG (${headband.storageValue})';

  static String headsetSerialLabel(String btKeyHex) {
    final trimmed = btKeyHex.trim();
    if (trimmed.toUpperCase().startsWith('EPOCX-')) return trimmed;
    return 'EPOCX-$trimmed';
  }
}

/// EasyTimeSync `stream_start` capture point (emotiv-lsl outlet creation).
class StreamStartSync {
  const StreamStartSync({
    required this.datetimeUtc,
    required this.lslLocalOffsetSeconds,
  });

  final DateTime datetimeUtc;
  final double lslLocalOffsetSeconds;

  /// Capture wall UTC + epoch-seconds offset (Flutter sample timestamp domain).
  factory StreamStartSync.capture([DateTime? now]) {
    final wall = (now ?? DateTime.now()).toUtc();
    return StreamStartSync(
      datetimeUtc: wall,
      lslLocalOffsetSeconds: wall.microsecondsSinceEpoch / 1e6,
    );
  }

  String get datetimeReadable => EmotivLslOutletMeta.readableDtStr(datetimeUtc);
}

/// Device fields mirroring `_append_usb_device_desc` for BLE sessions.
class EmotivLslDeviceDesc {
  const EmotivLslDeviceDesc({
    this.usbDongleSerial,
    this.headsetSerial,
    this.headsetFw,
    this.dongleFw,
    required this.cryptoVersion,
  });

  final String? usbDongleSerial;
  final String? headsetSerial;
  final String? headsetFw;
  final String? dongleFw;
  final String cryptoVersion;

  factory EmotivLslDeviceDesc.fromSession({
    required String btKeyHex,
    required HeadsetConfig config,
    required bool isV4,
  }) {
    final serial = btKeyHex.trim();
    return EmotivLslDeviceDesc(
      usbDongleSerial: serial.isEmpty ? null : serial,
      headsetSerial: serial.isEmpty
          ? null
          : EmotivLslOutletMeta.headsetSerialLabel(serial),
      headsetFw: config.headsetFirmwareHex,
      dongleFw: config.dongleFirmware == 0
          ? null
          : '0x${(config.dongleFirmware & 0xFFFF).toRadixString(16).toUpperCase().padLeft(4, '0')}',
      cryptoVersion: isV4 ? 'V4' : 'V2',
    );
  }
}

/// Shared inputs for building emotiv-lsl-parity StreamInfo / XDF headers.
class EmotivLslOutletContext {
  const EmotivLslOutletContext({
    required this.sourceId,
    required this.hostname,
    required this.sync,
    required this.device,
    required this.headband,
    required this.eegRateHz,
    required this.motionRateHz,
    required this.adcDiv,
    this.createdAt,
    this.uidSeed,
  });

  final String sourceId;
  final String hostname;
  final StreamStartSync sync;
  final EmotivLslDeviceDesc device;
  final HeadbandPosition headband;
  final double eegRateHz;
  final double motionRateHz;
  final double adcDiv;

  /// LSL `created_at` wall time in seconds (XDF headers).
  final double? createdAt;
  final int? uidSeed;

  factory EmotivLslOutletContext.fromSession({
    required Uint8List keyBytes,
    required String hostname,
    required HeadsetConfig config,
    required bool isV4,
    required HeadbandPosition headband,
    required String btKeyHex,
    StreamStartSync? sync,
    double? createdAt,
    int? uidSeed,
  }) {
    final captured = sync ?? StreamStartSync.capture();
    return EmotivLslOutletContext(
      sourceId: EmotivLslOutletMeta.lslSourceId(keyBytes),
      hostname: hostname,
      sync: captured,
      device: EmotivLslDeviceDesc.fromSession(
        btKeyHex: btKeyHex,
        config: config,
        isV4: isV4,
      ),
      headband: headband,
      eegRateHz: config.eegRateHz.toDouble(),
      motionRateHz: config.memsRateHz.toDouble(),
      adcDiv: EmotivLslOutletMeta.adcDivForResolution(config.eegResolutionBits),
      createdAt: createdAt ?? captured.lslLocalOffsetSeconds,
      uidSeed: uidSeed,
    );
  }
}

/// Builds LabRecorder / emotiv-lsl-compatible StreamHeader `<info>` XML.
class EmotivLslOutletXml {
  EmotivLslOutletXml._();

  static String buildEegInfoXml(EmotivLslOutletContext ctx) {
    final channels = StringBuffer();
    for (final label in EegSample.channelNames) {
      channels.write(_channelXml(
        label: label,
        unit: 'microvolts',
        type: 'EEG',
        scalingFactor: '1',
      ));
    }
    final streamSpecific = StringBuffer()
      ..write('<channels>${channels.toString()}</channels>')
      ..write('<cap><name>easycap-M1</name><labelscheme>10-20</labelscheme></cap>')
      ..write('<adc_div>${ctx.adcDiv}</adc_div>')
      ..write(
        '<adc_scale_note>${_esc(EmotivLslOutletMeta.adcScaleNote)}</adc_scale_note>',
      )
      ..write(
        '<eeg_layout>${_esc(EmotivLslOutletMeta.eegLayout)}</eeg_layout>',
      );
    return _infoXml(
      ctx: ctx,
      name: 'Epoc X',
      type: 'EEG',
      channelCount: EegSample.channelCount,
      nominalSrate: ctx.eegRateHz,
      streamSpecificDesc: streamSpecific.toString(),
    );
  }

  static String buildQualityInfoXml(EmotivLslOutletContext ctx) {
    final channels = StringBuffer();
    for (final label in EegSample.qualityChannelNames) {
      channels.write(_channelXml(
        label: label,
        unit: 'cq',
        type: 'CQ',
        scalingFactor: '1',
      ));
    }
    final streamSpecific = StringBuffer()
      ..write('<channels>${channels.toString()}</channels>')
      ..write('<cap><name>easycap-M1</name><labelscheme>10-20</labelscheme></cap>')
      ..write('<cq_note>${_esc(EmotivLslOutletMeta.cqNote)}</cq_note>');
    return _infoXml(
      ctx: ctx,
      name: EegSample.qualityStreamName,
      type: EegSample.qualityStreamType,
      channelCount: EegSample.channelCount,
      nominalSrate: ctx.eegRateHz,
      streamSpecificDesc: streamSpecific.toString(),
    );
  }

  static String buildMotionInfoXml(EmotivLslOutletContext ctx) {
    final channels = StringBuffer();
    const labels = MotionSample.channelNames;
    for (var i = 0; i < labels.length; i++) {
      if (i < 4) {
        channels.write(_channelXml(
          label: labels[i],
          unit: 'normalized',
          type: 'QUAT',
          scalingFactor: '16384',
        ));
      } else if (i < 7) {
        channels.write(_channelXml(
          label: labels[i],
          unit: 'g',
          type: 'ACC',
          scalingFactor: '8191',
        ));
      } else {
        channels.write(_channelXml(
          label: labels[i],
          unit: 'uT',
          type: 'MAG',
          scalingFactor: '6',
        ));
      }
    }
    final layout = EmotivLslOutletMeta.motionLayout(ctx.headband);
    final streamSpecific = StringBuffer()
      ..write('<channels>${channels.toString()}</channels>')
      ..write('<motion_layout>${_esc(layout)}</motion_layout>')
      ..write(
        '<headband_position>${_esc(ctx.headband.storageValue)}</headband_position>',
      );
    return _infoXml(
      ctx: ctx,
      name: 'Epoc X Motion',
      type: EmotivLslOutletMeta.motionStreamType,
      channelCount: MotionSample.channelCount,
      nominalSrate: ctx.motionRateHz,
      streamSpecificDesc: streamSpecific.toString(),
    );
  }

  static String _channelXml({
    required String label,
    required String unit,
    required String type,
    required String scalingFactor,
  }) {
    return '<channel>'
        '<label>${_esc(label)}</label>'
        '<unit>${_esc(unit)}</unit>'
        '<type>${_esc(type)}</type>'
        '<scaling_factor>$scalingFactor</scaling_factor>'
        '</channel>';
  }

  static String _infoXml({
    required EmotivLslOutletContext ctx,
    required String name,
    required String type,
    required int channelCount,
    required double nominalSrate,
    required String streamSpecificDesc,
  }) {
    final uid = _syntheticUid(name, ctx.sourceId, ctx.uidSeed);
    final createdAt = ctx.createdAt ?? ctx.sync.lslLocalOffsetSeconds;
    final device = _deviceDescXml(ctx.device);
    final common = _commonDescXml(ctx.sync);
    return '<?xml version="1.0"?>'
        '<info>'
        '<name>${_esc(name)}</name>'
        '<type>${_esc(type)}</type>'
        '<channel_count>$channelCount</channel_count>'
        '<nominal_srate>$nominalSrate</nominal_srate>'
        '<channel_format>float32</channel_format>'
        '<source_id>${_esc(ctx.sourceId)}</source_id>'
        '<uid>$uid</uid>'
        '<session_id>default</session_id>'
        '<hostname>${_esc(ctx.hostname)}</hostname>'
        '<created_at>$createdAt</created_at>'
        '<version>1.0</version>'
        '<desc>$streamSpecificDesc$device$common</desc>'
        '</info>';
  }

  static String _deviceDescXml(EmotivLslDeviceDesc d) {
    final b = StringBuffer();
    if (d.usbDongleSerial != null && d.usbDongleSerial!.isNotEmpty) {
      b.write(
        '<usb_dongle_serial>${_esc(d.usbDongleSerial!)}</usb_dongle_serial>',
      );
    }
    if (d.headsetSerial != null && d.headsetSerial!.isNotEmpty) {
      b.write('<headset_serial>${_esc(d.headsetSerial!)}</headset_serial>');
    }
    if (d.headsetFw != null && d.headsetFw!.isNotEmpty) {
      b.write('<headset_fw>${_esc(d.headsetFw!)}</headset_fw>');
    }
    if (d.dongleFw != null && d.dongleFw!.isNotEmpty) {
      b.write('<dongle_fw>${_esc(d.dongleFw!)}</dongle_fw>');
    }
    b.write('<crypto_version>${_esc(d.cryptoVersion)}</crypto_version>');
    return b.toString();
  }

  static String _commonDescXml(StreamStartSync sync) {
    return '<manufacturer>${EmotivLslOutletMeta.manufacturer}</manufacturer>'
        '<version>${EmotivLslOutletMeta.appVersion}</version>'
        '<description>${_esc(EmotivLslOutletMeta.description)}</description>'
        '<phopylslhelper>'
        '<version>${EmotivLslOutletMeta.phopylslhelperVersion}</version>'
        '<stream_start_datetime>${_esc(sync.datetimeReadable)}</stream_start_datetime>'
        '<stream_start_lsl_local_offset_seconds>${sync.lslLocalOffsetSeconds}</stream_start_lsl_local_offset_seconds>'
        '</phopylslhelper>';
  }

  static String _syntheticUid(String name, String sourceId, int? seed) {
    final material = '$name|$sourceId|${seed ?? DateTime.now().microsecondsSinceEpoch}';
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

/// Applies emotiv-lsl-parity `desc` children onto an LSL XML description root.
class EmotivLslOutletDescApplier {
  EmotivLslOutletDescApplier._();

  static void applyEeg(dynamic root, EmotivLslOutletContext ctx) {
    _addChannels(
      root,
      labels: EegSample.channelNames,
      unit: 'microvolts',
      type: 'EEG',
      scalingFactor: '1',
    );
    _addCap(root);
    root.addChildValue('adc_div', '${ctx.adcDiv}');
    root.addChildValue('adc_scale_note', EmotivLslOutletMeta.adcScaleNote);
    root.addChildValue('eeg_layout', EmotivLslOutletMeta.eegLayout);
    _addDevice(root, ctx.device);
    _addCommon(root, ctx.sync);
  }

  static void applyQuality(dynamic root, EmotivLslOutletContext ctx) {
    _addChannels(
      root,
      labels: EegSample.qualityChannelNames,
      unit: 'cq',
      type: 'CQ',
      scalingFactor: '1',
    );
    _addCap(root);
    root.addChildValue('cq_note', EmotivLslOutletMeta.cqNote);
    _addDevice(root, ctx.device);
    _addCommon(root, ctx.sync);
  }

  static void applyMotion(dynamic root, EmotivLslOutletContext ctx) {
    final channels = root.addChildElement('channels');
    const labels = MotionSample.channelNames;
    for (var i = 0; i < labels.length; i++) {
      final ch = channels.addChildElement('channel');
      ch.addChildValue('label', labels[i]);
      if (i < 4) {
        ch.addChildValue('unit', 'normalized');
        ch.addChildValue('type', 'QUAT');
        ch.addChildValue('scaling_factor', '16384');
      } else if (i < 7) {
        ch.addChildValue('unit', 'g');
        ch.addChildValue('type', 'ACC');
        ch.addChildValue('scaling_factor', '8191');
      } else {
        ch.addChildValue('unit', 'uT');
        ch.addChildValue('type', 'MAG');
        ch.addChildValue('scaling_factor', '6');
      }
    }
    root.addChildValue(
      'motion_layout',
      EmotivLslOutletMeta.motionLayout(ctx.headband),
    );
    root.addChildValue('headband_position', ctx.headband.storageValue);
    _addDevice(root, ctx.device);
    _addCommon(root, ctx.sync);
  }

  static void _addChannels(
    dynamic root, {
    required List<String> labels,
    required String unit,
    required String type,
    required String scalingFactor,
  }) {
    final channels = root.addChildElement('channels');
    for (final label in labels) {
      final ch = channels.addChildElement('channel');
      ch.addChildValue('label', label);
      ch.addChildValue('unit', unit);
      ch.addChildValue('type', type);
      ch.addChildValue('scaling_factor', scalingFactor);
    }
  }

  static void _addCap(dynamic root) {
    final cap = root.addChildElement('cap');
    cap.addChildValue('name', 'easycap-M1');
    cap.addChildValue('labelscheme', '10-20');
  }

  static void _addDevice(dynamic root, EmotivLslDeviceDesc d) {
    if (d.usbDongleSerial != null && d.usbDongleSerial!.isNotEmpty) {
      root.addChildValue('usb_dongle_serial', d.usbDongleSerial!);
    }
    if (d.headsetSerial != null && d.headsetSerial!.isNotEmpty) {
      root.addChildValue('headset_serial', d.headsetSerial!);
    }
    if (d.headsetFw != null && d.headsetFw!.isNotEmpty) {
      root.addChildValue('headset_fw', d.headsetFw!);
    }
    if (d.dongleFw != null && d.dongleFw!.isNotEmpty) {
      root.addChildValue('dongle_fw', d.dongleFw!);
    }
    root.addChildValue('crypto_version', d.cryptoVersion);
  }

  static void _addCommon(dynamic root, StreamStartSync sync) {
    root.addChildValue('manufacturer', EmotivLslOutletMeta.manufacturer);
    root.addChildValue('version', EmotivLslOutletMeta.appVersion);
    root.addChildValue('description', EmotivLslOutletMeta.description);
    final pho = root.addChildElement('phopylslhelper');
    pho.addChildValue('version', EmotivLslOutletMeta.phopylslhelperVersion);
    pho.addChildValue('stream_start_datetime', sync.datetimeReadable);
    pho.addChildValue(
      'stream_start_lsl_local_offset_seconds',
      '${sync.lslLocalOffsetSeconds}',
    );
  }
}
