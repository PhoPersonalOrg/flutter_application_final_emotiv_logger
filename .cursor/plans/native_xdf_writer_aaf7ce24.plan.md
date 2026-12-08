---
name: Native XDF Writer
overview: Add a pure-Dart LabRecorder-compatible XDF 1.0 writer package, then wire an XdfSink into the existing SampleHub pipeline so each session writes recording.xdf with the same EEG / eQuality / Motion streams LabRecorder would capture from the app's LSL outlets.
todos:
  - id: pkg-xdf-writer
    content: Create packages/xdf with LabRecorder Writer-profile API (VarLenInt, chunks, samples, offsets, boundary, footers, optional .xdfz gzip)
    status: completed
  - id: pkg-xdf-tests
    content: "Add package unit tests: binary fixtures matching C++ test_xdf_writer semantics, implicit timestamps, string VarLenInt, round-trip structural asserts"
    status: completed
  - id: hub-xdf-queue
    content: Extend SampleHub with first-class xdf queues/signals (EEG+Motion) parallel to CSV/LSL
    status: completed
  - id: xdf-sink
    content: "Implement lib/sinks/xdf_sink.dart: open recording.xdf, headers, drain samples with compression, 5s offsets / 10s boundaries, footers on stop"
    status: completed
  - id: wire-session
    content: Wire XdfSink into AcquisitionSession start/teardown; add xdfEnabled setting + settings UI; list recording.xdf in session transfer/sync
    status: completed
  - id: app-tests-docs
    content: Add Flutter tests for XdfSink/SampleHub wiring and document XDF output in README
    status: completed
isProject: false
---

# Native LabRecorder-compatible XDF writing for Flutter