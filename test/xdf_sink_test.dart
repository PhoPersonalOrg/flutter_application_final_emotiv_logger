import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_emotiv_logger/decode/crypto_codec.dart';
import 'package:flutter_emotiv_logger/decode/decode_pipeline.dart';
import 'package:flutter_emotiv_logger/decode/device_identity.dart';
import 'package:flutter_emotiv_logger/decode/headset_config.dart';
import 'package:flutter_emotiv_logger/domain/acquisition_health.dart';
import 'package:flutter_emotiv_logger/domain/samples.dart';
import 'package:flutter_emotiv_logger/sinks/csv_sink.dart';
import 'package:flutter_emotiv_logger/sinks/emotiv_lsl_outlet_meta.dart';
import 'package:flutter_emotiv_logger/sinks/pholog_outlet_meta.dart';
import 'package:flutter_emotiv_logger/sinks/sample_hub.dart';
import 'package:flutter_emotiv_logger/sinks/xdf_sink.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xdf/xdf.dart';

final _testKeyBytes = Uint8List.fromList(
  List<int>.generate(16, (i) => 0xA0 + i),
);
const _testBtKeyHex = 'E50202E9';
final _testHeadsetConfig = HeadsetConfig.bleDefaults(
  headsetFirmware: 0x0720,
  serialHex: _testBtKeyHex,
);

Future<void> _startXdf(
  XdfSink sink, {
  required bool enabled,
  required String? sessionDir,
  String hostname = 'LabPhone',
  double eegRateHz = 128,
  double motionRateHz = 32,
  HeadbandPosition headband = HeadbandPosition.top,
}) {
  return sink.startSession(
    enabled: enabled,
    sessionDir: sessionDir,
    keyBytes: _testKeyBytes,
    btKeyHex: _testBtKeyHex,
    headsetConfig: _testHeadsetConfig,
    isV4: false,
    headbandPosition: headband,
    hostname: hostname,
    eegRateHz: eegRateHz,
    motionRateHz: motionRateHz,
  );
}

void _expectEmotivLslParity(
  String xml, {
  required String name,
  required String type,
}) {
  expect(xml, contains('<name>$name</name>'));
  expect(xml, contains('<type>$type</type>'));
  expect(xml, contains('<source_id>Emotiv Epoc X_8_'));
  expect(xml, contains('<manufacturer>emotiv_lsl</manufacturer>'));
  expect(xml, contains('<version>0.1.4</version>'));
  expect(xml, contains('<phopylslhelper>'));
  expect(xml, contains('<version>1.0.3</version>'));
  expect(xml, contains('<stream_start_datetime>'));
  expect(xml, contains('<stream_start_lsl_local_offset_seconds>'));
  expect(
    RegExp(
      r'<stream_start_datetime>\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} (AM|PM)</stream_start_datetime>',
    ).hasMatch(xml),
    isTrue,
  );
  expect(xml, contains('<crypto_version>V2</crypto_version>'));
  expect(xml, contains('<usb_dongle_serial>E50202E9</usb_dongle_serial>'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('SampleHub fans EEG/Motion to XDF queues independently', () {
    var health = const AcquisitionHealth();
    final hub = SampleHub(
      xdfCapacity: 2,
      onHealth: (fn) => health = fn(health),
    );

    for (var i = 0; i < 4; i++) {
      hub.publishDecode(
        DecodeEegOk(
          EegSample(
            values: List.filled(14, i.toDouble()),
            receiveMonoUs: i * 1000,
            wallClock: DateTime.fromMillisecondsSinceEpoch(i),
          ),
        ),
      );
    }
    expect(health.xdfDropped, greaterThan(0));
    expect(hub.takeXdfEeg().length, 2);

    hub.publishDecode(
      DecodeMotionOk(
        MotionSample(
          values: List.filled(10, 1.0),
          receiveMonoUs: 50,
          wallClock: DateTime.fromMillisecondsSinceEpoch(50),
        ),
      ),
    );
    expect(hub.takeXdfMotion(), hasLength(1));
    hub.dispose();
  });

  test(
    'XdfSink writes LabRecorder-shaped recording.xdf for EEG/CQ/Motion',
    () async {
      final tmp = await Directory.systemTemp.createTemp('xdf_sink_');
      addTearDown(() => tmp.delete(recursive: true));

      var health = const AcquisitionHealth();
      final hub = SampleHub(onHealth: (fn) => health = fn(health));
      final sink = XdfSink(hub: hub, onHealth: (fn) => health = fn(health));

      await _startXdf(
        sink,
        enabled: true,
        sessionDir: tmp.path,
        hostname: 'LabPhone',
        eegRateHz: 128,
        motionRateHz: 32,
      );
      expect(health.xdfPath, endsWith('recording.xdf'));
      expect(File('${tmp.path}/recording.xdf').existsSync(), isTrue);

      final grades = List<int>.generate(14, (i) => i % 5 == 3 ? 4 : i % 3);
      for (var i = 0; i < 5; i++) {
        hub.publishDecode(
          DecodeEegOk(
            EegSample(
              values: List.filled(14, i.toDouble()),
              receiveMonoUs: (1e6 + i * (1e6 / 128)).round(),
              wallClock: DateTime.fromMillisecondsSinceEpoch(1000 + i),
              contactQualityGrades: grades,
              overallCq: 40,
            ),
          ),
        );
      }
      hub.publishDecode(
        DecodeMotionOk(
          MotionSample(
            values: List.filled(10, 0.5),
            receiveMonoUs: 1001000,
            wallClock: DateTime.fromMillisecondsSinceEpoch(1001),
          ),
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sink.flush();
      await sink.stop();
      await hub.dispose();

      final path = '${tmp.path}/recording.xdf';
      final result = readXdfFile(path);
      expect(result.whereTag(XdfChunkTag.fileHeader), hasLength(1));
      expect(result.whereTag(XdfChunkTag.streamHeader).length, 5);
      expect(result.whereTag(XdfChunkTag.samples), isNotEmpty);
      expect(result.whereTag(XdfChunkTag.streamFooter).length, 5);

      final headers = result.whereTag(XdfChunkTag.streamHeader).toList();
      final eegXml = chunkXml(headers[0]);
      final cqXml = chunkXml(headers[1]);
      final motionXml = chunkXml(headers[2]);

      _expectEmotivLslParity(eegXml, name: 'Epoc X', type: 'EEG');
      expect(eegXml, contains('<hostname>LabPhone</hostname>'));
      expect(eegXml, contains('<scaling_factor>1</scaling_factor>'));
      expect(eegXml, contains('<adc_div>7.8</adc_div>'));
      expect(eegXml, contains('<adc_scale_note>'));
      expect(eegXml, contains('<eeg_layout>'));
      expect(eegXml, contains('<cap><name>easycap-M1</name>'));

      _expectEmotivLslParity(cqXml, name: 'Epoc X eQuality', type: 'Raw');
      expect(cqXml, contains('<label>qAF3</label>'));
      expect(cqXml, contains('<cq_note>'));

      _expectEmotivLslParity(
        motionXml,
        name: 'Epoc X Motion',
        type: EmotivLslOutletMeta.motionStreamType,
      );
      expect(motionXml, contains('<type>QUAT</type>'));
      expect(motionXml, contains('<scaling_factor>16384</scaling_factor>'));
      expect(motionXml, contains('<type>ACC</type>'));
      expect(motionXml, contains('<type>MAG</type>'));
      expect(motionXml, contains('<headband_position>top</headband_position>'));
      expect(motionXml, contains('<motion_layout>'));

      final sourceId = EmotivLslOutletMeta.lslSourceId(_testKeyBytes);
      expect(eegXml, contains('<source_id>$sourceId</source_id>'));
      expect(cqXml, contains('<source_id>$sourceId</source_id>'));
      expect(motionXml, contains('<source_id>$sourceId</source_id>'));

      final footer = chunkXml(result.whereTag(XdfChunkTag.streamFooter).first);
      expect(footer, contains('<sample_count>5</sample_count>'));
      expect(footer, isNot(contains('<writer>')));

      final eegSamples = result
          .whereTag(XdfChunkTag.samples)
          .where((c) => c.streamId == 1)
          .toList();
      expect(eegSamples, isNotEmpty);
      final parsed = parseFloat32Samples(
        eegSamples.first.content,
        channelCount: 14,
        nominalSrate: 128,
      );
      expect(parsed.values.length, greaterThanOrEqualTo(14));
    },
  );

  test('XdfSink disabled leaves no recording.xdf', () async {
    final tmp = await Directory.systemTemp.createTemp('xdf_sink_off_');
    addTearDown(() => tmp.delete(recursive: true));

    var health = const AcquisitionHealth();
    final hub = SampleHub(onHealth: (_) {});
    final sink = XdfSink(hub: hub, onHealth: (fn) => health = fn(health));
    await _startXdf(sink, enabled: false, sessionDir: tmp.path);
    expect(File('${tmp.path}/recording.xdf').existsSync(), isFalse);
    expect(health.xdfMessage, contains('disabled'));
    await sink.stop();
    await hub.dispose();
  });

  test(
    'XDF on writes recording.xdf beside CSV; XDF off leaves CSV only',
    () async {
      final tmp = await Directory.systemTemp.createTemp('xdf_csv_dual_');
      addTearDown(() => tmp.delete(recursive: true));

      final dis2a25 = CryptoCodec.hexToBytes('e50202e92b');
      final cfgBytes = CryptoCodec.hexToBytes('010001104010');
      final cfg = HeadsetConfig.parseBleMode81072f44(
        buf6: cfgBytes,
        serialBytes: dis2a25,
        fw2b: CryptoCodec.hexToBytes('0752'),
      );
      final identity = DeviceIdentityResolver().resolveBleIdentity(
        deviceName: 'EPOCX (E50202E9)',
        dis0x2A25Bytes: dis2a25,
        firmwareVersion: cfg.headsetFirmware,
        keyMode: cfg.mode,
      );

      Future<String> runSession({required bool xdfEnabled}) async {
        var health = const AcquisitionHealth();
        final hub = SampleHub(onHealth: (_) {});
        final csv = CsvSink(hub: hub);
        final xdf = XdfSink(hub: hub, onHealth: (fn) => health = fn(health));

        final start = await csv.startSession(
          saveDirectory: tmp.path,
          identity: identity,
          headsetConfig: cfg,
          eegResolutionBits: cfg.eegResolutionBits,
        );
        await xdf.startSession(
          enabled: xdfEnabled,
          sessionDir: start.sessionPath,
          keyBytes: identity.keyBytes,
          btKeyHex: identity.btKeyHex,
          headsetConfig: cfg,
          isV4: identity.sessionKey.isV4,
          headbandPosition: HeadbandPosition.top,
          eegRateHz: cfg.eegRateHz.toDouble(),
          motionRateHz: cfg.memsRateHz.toDouble(),
        );

        hub.publishDecode(
          DecodeEegOk(
            EegSample(
              values: List.filled(14, 1.0),
              receiveMonoUs: 1000,
              wallClock: DateTime.fromMillisecondsSinceEpoch(1000),
            ),
          ),
        );
        hub.publishDecode(
          DecodeMotionOk(
            MotionSample(
              values: List.filled(10, 0.25),
              receiveMonoUs: 1050,
              wallClock: DateTime.fromMillisecondsSinceEpoch(1050),
            ),
          ),
        );

        await Future<void>.delayed(const Duration(milliseconds: 30));
        await csv.flush();
        await xdf.flush();
        await csv.stop();
        await xdf.stop();
        await hub.dispose();

        expect(File('${start.sessionPath}/eeg.csv').existsSync(), isTrue);
        expect(File('${start.sessionPath}/motion.csv').existsSync(), isTrue);
        expect(File('${start.sessionPath}/cq.csv').existsSync(), isTrue);
        expect(File('${start.sessionPath}/session.json').existsSync(), isTrue);

        if (xdfEnabled) {
          expect(health.xdfPath, endsWith('recording.xdf'));
          expect(
            File('${start.sessionPath}/recording.xdf').existsSync(),
            isTrue,
          );
          final chunks = readXdfFile('${start.sessionPath}/recording.xdf');
          expect(chunks.whereTag(XdfChunkTag.streamHeader).length, 5);
          expect(chunks.whereTag(XdfChunkTag.streamFooter), isNotEmpty);
          final eegXml = chunkXml(
            chunks.whereTag(XdfChunkTag.streamHeader).first,
          );
          expect(eegXml, contains('<phopylslhelper>'));
          expect(eegXml, contains('<source_id>Emotiv Epoc X_8_'));
        } else {
          expect(
            File('${start.sessionPath}/recording.xdf').existsSync(),
            isFalse,
          );
          expect(health.xdfMessage, contains('disabled'));
        }
        return start.sessionPath;
      }

      await runSession(xdfEnabled: true);
      await runSession(xdfEnabled: false);
    },
  );

  test(
    'split seals two sessions and keeps the gap in the second folder',
    () async {
      final tmp = await Directory.systemTemp.createTemp('xdf_csv_split_');
      addTearDown(() => tmp.delete(recursive: true));

      final dis2a25 = CryptoCodec.hexToBytes('e50202e92b');
      final cfgBytes = CryptoCodec.hexToBytes('010001104010');
      final cfg = HeadsetConfig.parseBleMode81072f44(
        buf6: cfgBytes,
        serialBytes: dis2a25,
        fw2b: CryptoCodec.hexToBytes('0752'),
      );
      final identity = DeviceIdentityResolver().resolveBleIdentity(
        deviceName: 'EPOCX (E50202E9)',
        dis0x2A25Bytes: dis2a25,
        firmwareVersion: cfg.headsetFirmware,
        keyMode: cfg.mode,
      );

      var health = const AcquisitionHealth();
      final hub = SampleHub(onHealth: (_) {});
      final csv = CsvSink(hub: hub);
      final xdf = XdfSink(hub: hub, onHealth: (fn) => health = fn(health));
      addTearDown(() async {
        await csv.stop();
        await xdf.stop();
        await hub.dispose();
      });

      Future<String> openSession() async {
        final start = await csv.startSession(
          saveDirectory: tmp.path,
          identity: identity,
          headsetConfig: cfg,
          eegResolutionBits: cfg.eegResolutionBits,
        );
        await xdf.startSession(
          enabled: true,
          sessionDir: start.sessionPath,
          keyBytes: identity.keyBytes,
          btKeyHex: identity.btKeyHex,
          headsetConfig: cfg,
          isV4: identity.sessionKey.isV4,
          headbandPosition: HeadbandPosition.top,
          eegRateHz: cfg.eegRateHz.toDouble(),
          motionRateHz: cfg.memsRateHz.toDouble(),
        );
        return start.sessionPath;
      }

      void publishEeg(double marker, int count, int monoOrigin) {
        for (var i = 0; i < count; i++) {
          hub.publishDecode(
            DecodeEegOk(
              EegSample(
                values: List<double>.filled(14, marker),
                receiveMonoUs: monoOrigin + i * 1000,
                wallClock: DateTime.fromMillisecondsSinceEpoch(
                  1_700_000_000_000 + i,
                ),
              ),
            ),
          );
        }
      }

      void publishMotion(double marker, int monoUs) {
        hub.publishDecode(
          DecodeMotionOk(
            MotionSample(
              values: List<double>.filled(10, marker),
              receiveMonoUs: monoUs,
              wallClock: DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000),
            ),
          ),
        );
      }

      const firstCount = 4;
      const gapCount = 70;
      const secondCount = 2;

      final firstPath = await openSession();
      publishEeg(1.0, firstCount, 1_000_000);
      publishMotion(0.5, 1_050_000);

      // Seal both before the gap so those samples cannot land in the first folder.
      final csvSeal = csv.stop();
      final xdfSeal = xdf.stop();
      await csvSeal;
      await xdfSeal;

      publishEeg(7.0, gapCount, 2_000_000);
      publishMotion(1.5, 2_050_000);

      final secondPath = await openSession();
      expect(secondPath, isNot(firstPath));
      publishEeg(3.0, secondCount, 3_000_000);
      publishMotion(2.5, 3_050_000);
      await csv.stop();
      await xdf.stop();

      void expectSegment(
        String path, {
        required int eegCount,
        required int motionCount,
        required String presentMarker,
        required List<String> absentMarkers,
      }) {
        final meta = jsonDecode(File('$path/session.json').readAsStringSync());
        expect(meta, isA<Map>());
        expect((meta as Map)['recordingStatus'], 'complete');
        expect(meta['endedAt'], isNotNull);

        final eegLines = File('$path/eeg.csv').readAsLinesSync();
        final motionLines = File('$path/motion.csv').readAsLinesSync();
        final cqLines = File('$path/cq.csv').readAsLinesSync();
        expect(eegLines.length, eegCount + 1);
        expect(cqLines.length, eegCount + 1);
        expect(motionLines.length, motionCount + 1);
        final eegBody = eegLines.skip(1).join('\n');
        expect(eegBody, contains(presentMarker));
        for (final absent in absentMarkers) {
          expect(eegBody, isNot(contains(absent)));
        }

        expect(File('$path/recording.xdf').existsSync(), isTrue);
        final chunks = readXdfFile('$path/recording.xdf');
        expect(chunks.whereTag(XdfChunkTag.streamHeader).length, 5);
        final footer = chunkXml(
          chunks.whereTag(XdfChunkTag.streamFooter).first,
        );
        expect(footer, contains('<sample_count>$eegCount</sample_count>'));
      }

      expectSegment(
        firstPath,
        eegCount: firstCount,
        motionCount: 1,
        presentMarker: '1.0',
        absentMarkers: const ['7.0', '3.0'],
      );
      expectSegment(
        secondPath,
        eegCount: gapCount + secondCount,
        motionCount: 2,
        presentMarker: '7.0',
        absentMarkers: const ['1.0'],
      );
      final secondEeg = File('$secondPath/eeg.csv').readAsStringSync();
      expect(secondEeg, contains('3.0'));
      final secondMotion = File('$secondPath/motion.csv').readAsStringSync();
      expect(secondMotion, contains('1.5'));
      expect(secondMotion, contains('2.5'));
      expect(secondMotion, isNot(contains('0.5')));
      expect(health.xdfPath, endsWith('recording.xdf'));
    },
  );

  test('XdfSink writes TextLogger and EventBoard string samples', () async {
    final tmp = await Directory.systemTemp.createTemp('xdf_markers_');
    addTearDown(() => tmp.delete(recursive: true));

    final hub = SampleHub(onHealth: (_) {});
    final sink = XdfSink(hub: hub, onHealth: (_) {});
    await _startXdf(
      sink,
      enabled: true,
      sessionDir: tmp.path,
      hostname: 'LabPhone',
      motionRateHz: 0,
    );

    const note = 'hello, "note"';
    const event = 'TASK_START|Start Task|2026-12-17T10:00:00';
    const noteTs = 1700000000.5;
    const eventTs = 1700000001.25;
    sink.writeMarker(
      stream: PhoLogMarkerStream.text,
      timestampSeconds: noteTs,
      message: note,
    );
    sink.writeMarker(
      stream: PhoLogMarkerStream.event,
      timestampSeconds: eventTs,
      message: event,
    );
    await sink.stop();
    await hub.dispose();

    final result = readXdfFile('${tmp.path}/recording.xdf');
    final headers = result.whereTag(XdfChunkTag.streamHeader).toList();
    expect(headers.length, 4);

    final textHeader = headers.singleWhere(
      (chunk) => chunkXml(chunk).contains('<name>TextLogger</name>'),
    );
    final eventHeader = headers.singleWhere(
      (chunk) => chunkXml(chunk).contains('<name>EventBoard</name>'),
    );
    final textXml = chunkXml(textHeader);
    final eventXml = chunkXml(eventHeader);

    expect(textXml, contains('<type>Markers</type>'));
    expect(textXml, contains('<channel_format>string</channel_format>'));
    expect(textXml, contains('<nominal_srate>0</nominal_srate>'));
    expect(textXml, contains('<source_id>textlogger_001</source_id>'));
    expect(textXml, contains('<manufacturer>PhoLogToLabStreamingLayer</manufacturer>'));
    expect(textXml, contains('<version>2.1</version>'));
    expect(textXml, contains('<phopylslhelper>'));
    expect(textXml, contains('<version>1.0.3</version>'));
    expect(textXml, contains('<hostname>LabPhone</hostname>'));

    expect(eventXml, contains('<type>Markers</type>'));
    expect(eventXml, contains('<channel_format>string</channel_format>'));
    expect(eventXml, contains('<source_id>eventboard_001</source_id>'));
    expect(eventXml, contains('EventBoard button events'));

    final textSample = result
        .whereTag(XdfChunkTag.samples)
        .singleWhere((chunk) => chunk.streamId == textHeader.streamId);
    final eventSample = result
        .whereTag(XdfChunkTag.samples)
        .singleWhere((chunk) => chunk.streamId == eventHeader.streamId);
    expect(_decodeStringSample(textSample.content), (noteTs, note));
    expect(_decodeStringSample(eventSample.content), (eventTs, event));

    final textFooter = chunkXml(
      result
          .whereTag(XdfChunkTag.streamFooter)
          .singleWhere((chunk) => chunk.streamId == textHeader.streamId),
    );
    expect(textFooter, contains('<sample_count>1</sample_count>'));
  });
}

(double, String) _decodeStringSample(Uint8List content) {
  var offset = 0;
  if (content[offset] != 4) {
    throw FormatException('expected fixlen sample count, got ${content[offset]}');
  }
  offset += 5;
  if (content[offset] != 8) {
    throw FormatException('expected explicit timestamp');
  }
  final timestamp = ByteData.sublistView(content, offset + 1, offset + 9)
      .getFloat64(0, Endian.little);
  offset += 9;
  final width = content[offset];
  late final int length;
  if (width == 1) {
    length = content[offset + 1];
    offset += 2;
  } else if (width == 4) {
    length = ByteData.sublistView(content, offset + 1, offset + 5)
        .getUint32(0, Endian.little);
    offset += 5;
  } else {
    throw FormatException('unexpected string length width $width');
  }
  final message = utf8.decode(content.sublist(offset, offset + length));
  return (timestamp, message);
}
