# xdf

Pure-Dart **LabRecorder-compatible XDF 1.0** writer.

Implements the **Writer profile** from
[`App-LabRecorder/docs/lsl-xdf-recording-spec.md`](../../../App-LabRecorder/docs/lsl-xdf-recording-spec.md)
(Spec Version 1.0): magic `XDF:`, chunk tags 1–6, VarLenInt / FixLenInt,
little-endian samples, Boundary UUID, ClockOffset formula, and StreamFooter XML.

## Usage

```dart
import 'package:xdf/xdf.dart';

final writer = XdfWriter('session.xdf');
writer.writeStreamHeader(1, streamHeaderXml);
writer.writeDataChunkFloat32(
  streamId: 1,
  timestamps: [1.0, 0.0, 0.0],
  multiplexed: [/* nSamples * nChannels */],
  channelCount: 14,
);
writer.writeStreamOffset(1, now: 10.0, offset: 0.0);
writer.writeBoundaryChunk();
writer.writeStreamFooter(1, buildStreamFooterXml(...));
writer.close();
```

`.xdfz` paths are written as **gzip** over the logical XDF byte stream (pyxdf-compatible).

## Conformance

- Matches C++ `App-LabRecorder/xdfwriter` on-disk layout.
- Unit tests mirror `xdfwriter/test_xdf_writer.cpp`.
