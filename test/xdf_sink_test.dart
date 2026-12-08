import 'dart:io';

import 'package:flutter_emotiv_logger/decode/decode_pipeline.dart';
import 'package:flutter_emotiv_logger/domain/acquisition_health.dart';
import 'package:flutter_emotiv_logger/domain/samples.dart';
import 'package:flutter_emotiv_logger/sinks/sample_hub.dart';
import 'package:flutter_emotiv_logger/sinks/xdf_sink.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xdf/xdf.dart';

void main() {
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

  test('XdfSink writes LabRecorder-shaped recording.xdf for EEG/CQ/Motion', () async {
    final tmp = await Directory.systemTemp.createTemp('xdf_sink_');
    addTearDown(() => tmp.delete(recursive: true));

    var health = const AcquisitionHealth();
    final hub = SampleHub(onHealth: (fn) => health = fn(health));
    final sink = XdfSink(hub: hub, onHealth: (fn) => health = fn(health));

    await sink.startSession(
      enabled: true,
      sessionDir: tmp.path,
      sourceId: 'test-source',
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
    expect(result.whereTag(XdfChunkTag.streamHeader).length, 3);
    expect(result.whereTag(XdfChunkTag.samples), isNotEmpty);
    expect(result.whereTag(XdfChunkTag.streamFooter).length, 3);

    final headers = result.whereTag(XdfChunkTag.streamHeader).toList();
    expect(chunkXml(headers[0]), contains('<name>Epoc X</name>'));
    expect(chunkXml(headers[0]), contains('<type>EEG</type>'));
    expect(chunkXml(headers[0]), contains('<hostname>LabPhone</hostname>'));
    expect(chunkXml(headers[1]), contains('<name>Epoc X eQuality</name>'));
    expect(chunkXml(headers[2]), contains('<name>Epoc X Motion</name>'));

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
  });

  test('XdfSink disabled leaves no recording.xdf', () async {
    final tmp = await Directory.systemTemp.createTemp('xdf_sink_off_');
    addTearDown(() => tmp.delete(recursive: true));

    var health = const AcquisitionHealth();
    final hub = SampleHub(onHealth: (_) {});
    final sink = XdfSink(hub: hub, onHealth: (fn) => health = fn(health));
    await sink.startSession(
      enabled: false,
      sessionDir: tmp.path,
      sourceId: 'x',
    );
    expect(File('${tmp.path}/recording.xdf').existsSync(), isFalse);
    expect(health.xdfMessage, contains('disabled'));
    await sink.stop();
    await hub.dispose();
  });
}
