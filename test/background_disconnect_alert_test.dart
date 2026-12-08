import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_emotiv_logger/acquisition/background_disconnect_alert.dart';
import 'package:flutter_emotiv_logger/domain/acquisition_health.dart';
import 'package:flutter_emotiv_logger/domain/acquisition_state.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements Timer {
  _FakeTimer();

  bool _isActive = true;

  @override
  void cancel() => _isActive = false;

  @override
  bool get isActive => _isActive;

  @override
  int get tick => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BackgroundDisconnectAlertController', () {
    late List<String> events;
    late BackgroundDisconnectAlertController controller;
    late List<void Function()> timerCallbacks;

    setUp(() {
      events = <String>[];
      timerCallbacks = <void Function()>[];
      controller = BackgroundDisconnectAlertController(
        grace: const Duration(seconds: 3),
        onFire: () => events.add('fire'),
        onDismiss: () => events.add('dismiss'),
        createTimer: (duration, callback) {
          // Fake timer: do not auto-fire; tests call callback manually.
          timerCallbacks.add(callback);
          return _FakeTimer();
        },
      );
    });

    tearDown(() {
      controller.dispose();
    });

    AcquisitionReconnecting reconnecting({int attempt = 1}) {
      return AcquisitionReconnecting(
        deviceName: 'EPOC',
        attempt: attempt,
        nextRetryIn: const Duration(seconds: 1),
        health: const AcquisitionHealth(),
      );
    }

    AcquisitionStreaming streaming() {
      return const AcquisitionStreaming(
        deviceName: 'EPOC',
        sessionDir: '/tmp/s',
        health: AcquisitionHealth(),
      );
    }

    void elapseGrace() {
      expect(timerCallbacks, isNotEmpty);
      final cb = timerCallbacks.removeLast();
      cb();
    }

    test('background + Reconnecting fires after grace', () {
      controller.onAcquisitionState(streaming());
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isTrue);
      expect(events, isEmpty);

      elapseGrace();
      expect(events, ['fire']);
      expect(controller.notifiedThisEpisode, isTrue);
      expect(controller.isArmed, isFalse);
    });

    test('reconnect before grace cancels without firing', () {
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isTrue);

      controller.onAcquisitionState(streaming());
      expect(controller.isArmed, isFalse);
      expect(events, isEmpty);
      expect(controller.notifiedThisEpisode, isFalse);
    });

    test('foreground reconnecting never arms', () {
      controller.setBackground(false);
      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isFalse);
      expect(events, isEmpty);
    });

    test('resume cancels pending timer and dismisses', () {
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isTrue);

      controller.onLifecycle(AppLifecycleState.resumed);
      expect(controller.isArmed, isFalse);
      expect(events, ['dismiss']);
    });

    test('inactive is not treated as background', () {
      controller.onLifecycle(AppLifecycleState.inactive);
      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isFalse);

      controller.onLifecycle(AppLifecycleState.paused);
      expect(controller.isArmed, isTrue);
    });

    test('one notification per disconnect episode', () {
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      elapseGrace();
      expect(events, ['fire']);

      // Still reconnecting / another attempt — do not re-arm.
      controller.onAcquisitionState(reconnecting(attempt: 2));
      expect(controller.isArmed, isFalse);

      // Failed give-up during same episode — still no second fire.
      controller.onAcquisitionState(
        const AcquisitionFailed(message: 'gave up'),
      );
      expect(controller.isArmed, isFalse);
      expect(events, ['fire']);
    });

    test('re-arms after Streaming then another link-loss', () {
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      elapseGrace();
      expect(events, ['fire']);

      controller.onAcquisitionState(streaming());
      expect(controller.notifiedThisEpisode, isFalse);

      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isTrue);
      elapseGrace();
      expect(events, ['fire', 'fire']);
    });

    test('entering background while already Reconnecting arms', () {
      controller.onAcquisitionState(reconnecting());
      expect(controller.isArmed, isFalse);

      controller.setBackground(true);
      expect(controller.isArmed, isTrue);
    });

    test('Idle / Stopping clear episode without firing', () {
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      controller.onAcquisitionState(const AcquisitionIdle());
      expect(controller.isArmed, isFalse);
      expect(controller.notifiedThisEpisode, isFalse);

      controller.onAcquisitionState(reconnecting());
      controller.onAcquisitionState(
        const AcquisitionStopping(deviceName: 'EPOC'),
      );
      expect(controller.isArmed, isFalse);
      expect(events, isEmpty);
    });

    test('grace elapsed after resume does not fire', () {
      controller.setBackground(true);
      controller.onAcquisitionState(reconnecting());
      final pending = timerCallbacks.last;
      controller.setBackground(false);
      expect(events, ['dismiss']);
      pending();
      expect(events, ['dismiss']);
    });
  });
}
