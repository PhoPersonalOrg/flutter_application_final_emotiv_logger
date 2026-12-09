import 'dart:io';

import 'package:flutter_emotiv_logger/app/desktop_tray.dart';
import 'package:flutter_emotiv_logger/domain/acquisition_health.dart';
import 'package:flutter_emotiv_logger/domain/acquisition_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TrayIconVisual.fromAcquisition', () {
    test('maps streaming to recording', () {
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionStreaming(
            deviceName: 'Epoc',
            sessionDir: '/tmp/s',
            health: AcquisitionHealth(),
          ),
        ),
        TrayIconVisual.recording,
      );
    });

    test('maps failed and reconnecting to error', () {
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionFailed(message: 'boom'),
        ),
        TrayIconVisual.error,
      );
      expect(
        TrayIconVisual.fromAcquisition(
          AcquisitionReconnecting(
            deviceName: 'Epoc',
            attempt: 1,
            nextRetryIn: const Duration(seconds: 1),
            health: const AcquisitionHealth(),
          ),
        ),
        TrayIconVisual.error,
      );
    });

    test('maps connecting and preparing to connected', () {
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionConnecting(deviceName: 'Epoc'),
        ),
        TrayIconVisual.connected,
      );
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionPreparing(deviceName: 'Epoc', sessionDir: '/tmp/s'),
        ),
        TrayIconVisual.connected,
      );
    });

    test('maps idle scanning stopping to noHeadset', () {
      expect(
        TrayIconVisual.fromAcquisition(const AcquisitionIdle()),
        TrayIconVisual.noHeadset,
      );
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionScanning(devices: []),
        ),
        TrayIconVisual.noHeadset,
      );
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionStopping(deviceName: 'Epoc'),
        ),
        TrayIconVisual.noHeadset,
      );
    });

    test('recording takes priority over connected-like states', () {
      // Streaming is the only recording visual; reconnecting is error.
      expect(
        TrayIconVisual.fromAcquisition(
          const AcquisitionStreaming(
            deviceName: 'Epoc',
            sessionDir: '/tmp/s',
            health: AcquisitionHealth(),
          ),
        ),
        isNot(TrayIconVisual.connected),
      );
    });

    test('asset paths and mac keys follow flash', () {
      final ext = Platform.isWindows ? 'ico' : 'png';
      expect(
        TrayIconVisual.recording.assetPath(flashOn: true),
        'assets/tray_status_recording.$ext',
      );
      expect(
        TrayIconVisual.recording.assetPath(flashOn: false),
        'assets/tray_status_recording_dim.$ext',
      );
      expect(
        TrayIconVisual.noHeadset.assetPath(flashOn: true),
        'assets/tray_status_no_headset.$ext',
      );
      expect(
        TrayIconVisual.recording.macIconKey(flashOn: false),
        'recordingDim',
      );
      expect(
        TrayIconVisual.noHeadset.macIconKey(flashOn: false),
        'noHeadset',
      );
    });
  });
}
