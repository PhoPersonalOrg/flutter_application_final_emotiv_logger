import 'dart:typed_data';

import 'package:flutter_emotiv_logger/decode/crypto_codec.dart';
import 'package:flutter_emotiv_logger/decode/headset_config.dart';
import 'package:flutter_emotiv_logger/sinks/emotiv_lsl_outlet_meta.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final keyBytes = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
  final cfg = HeadsetConfig.bleDefaults(
    headsetFirmware: 0x0720,
    serialHex: 'E50202E9',
  );
  final sync = StreamStartSync(
    datetimeUtc: DateTime.utc(2026, 12, 9, 19, 54, 37),
    lslLocalOffsetSeconds: 1733783677.123456,
  );
  final ctx = EmotivLslOutletContext(
    sourceId: EmotivLslOutletMeta.lslSourceId(keyBytes),
    hostname: 'LabPhone',
    sync: sync,
    device: EmotivLslDeviceDesc.fromSession(
      btKeyHex: 'E50202E9',
      config: cfg,
      isV4: false,
    ),
    headband: HeadbandPosition.top,
    eegRateHz: 128,
    motionRateHz: 32,
    adcDiv: 7.8,
    createdAt: sync.lslLocalOffsetSeconds,
    uidSeed: 42,
  );

  test('readableDtStr matches Python %Y-%m-%d %I:%M:%S %p UTC', () {
    expect(
      EmotivLslOutletMeta.readableDtStr(DateTime.utc(2026, 12, 9, 19, 54, 37)),
      '2026-12-09 07:54:37 PM',
    );
    expect(
      EmotivLslOutletMeta.readableDtStr(DateTime.utc(2026, 12, 9, 0, 5, 6)),
      '2026-12-09 12:05:06 AM',
    );
  });

  test('lslSourceId uses Emotiv Epoc X_8_<keyhex>', () {
    expect(
      EmotivLslOutletMeta.lslSourceId(keyBytes),
      startsWith('Emotiv Epoc X_8_'),
    );
    expect(
      EmotivLslOutletMeta.lslSourceId(keyBytes),
      'Emotiv Epoc X_8_0102030405060708090a0b0c0d0e0f10',
    );
  });

  test('EEG info XML has full emotiv-lsl desc + phopylslhelper', () {
    final xml = EmotivLslOutletXml.buildEegInfoXml(ctx);
    expect(xml, contains('<name>Epoc X</name>'));
    expect(xml, contains('<type>EEG</type>'));
    expect(xml, contains('<source_id>Emotiv Epoc X_8_'));
    expect(xml, contains('<hostname>LabPhone</hostname>'));
    expect(xml, contains('<manufacturer>emotiv_lsl</manufacturer>'));
    expect(xml, contains('<version>0.1.4</version>'));
    expect(xml, contains('<scaling_factor>1</scaling_factor>'));
    expect(xml, contains('<cap><name>easycap-M1</name>'));
    expect(xml, contains('<adc_div>7.8</adc_div>'));
    expect(xml, contains('<adc_scale_note>'));
    expect(xml, contains('<eeg_layout>'));
    expect(xml, contains('<usb_dongle_serial>E50202E9</usb_dongle_serial>'));
    expect(xml, contains('<headset_serial>EPOCX-E50202E9</headset_serial>'));
    expect(xml, contains('<headset_fw>0x0720</headset_fw>'));
    expect(xml, contains('<crypto_version>V2</crypto_version>'));
    expect(xml, contains('<phopylslhelper>'));
    expect(xml, contains('<version>1.0.3</version>'));
    expect(
      xml,
      contains(
        '<stream_start_datetime>2026-12-09 07:54:37 PM</stream_start_datetime>',
      ),
    );
    expect(
      xml,
      contains(
        '<stream_start_lsl_local_offset_seconds>1733783677.123456</stream_start_lsl_local_offset_seconds>',
      ),
    );
    expect(xml, isNot(contains('recording_start_')));
  });

  test('eQuality info XML has cq_note and CQ channels', () {
    final xml = EmotivLslOutletXml.buildQualityInfoXml(ctx);
    expect(xml, contains('<name>Epoc X eQuality</name>'));
    expect(xml, contains('<type>Raw</type>'));
    expect(xml, contains('<label>qAF3</label>'));
    expect(xml, contains('<type>CQ</type>'));
    expect(xml, contains('<cq_note>'));
    expect(xml, contains('<phopylslhelper>'));
    expect(xml, contains('<manufacturer>emotiv_lsl</manufacturer>'));
  });

  test('Motion info XML is SIGNAL with QUAT/ACC/MAG scaling', () {
    final xml = EmotivLslOutletXml.buildMotionInfoXml(ctx);
    expect(xml, contains('<name>Epoc X Motion</name>'));
    expect(xml, contains('<type>SIGNAL</type>'));
    expect(xml, isNot(contains('<type>Accelerometer</type>')));
    expect(xml, contains('<type>QUAT</type>'));
    expect(xml, contains('<scaling_factor>16384</scaling_factor>'));
    expect(xml, contains('<type>ACC</type>'));
    expect(xml, contains('<scaling_factor>8191</scaling_factor>'));
    expect(xml, contains('<type>MAG</type>'));
    expect(xml, contains('<scaling_factor>6</scaling_factor>'));
    expect(xml, contains('<headband_position>top</headband_position>'));
    expect(xml, contains('<motion_layout>'));
    expect(xml, contains('Q/ACC/MAG (top)'));
    expect(xml, contains('<phopylslhelper>'));
  });
}
