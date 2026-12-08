import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../domain/acquisition_state.dart';

/// macOS menu-bar status item + hide-on-close window lifecycle.
class MacosMenuBarController with WindowListener {
  MacosMenuBarController._();

  static final MacosMenuBarController instance = MacosMenuBarController._();

  static const _channelName = 'emotiv_logger/menubar';
  static const _channel = MethodChannel(_channelName);

  bool _initialized = false;

  /// Call once from [main] on macOS before [runApp].
  Future<void> ensureInitialized() async {
    if (!Platform.isMacOS || _initialized) return;
    await windowManager.ensureInitialized();

    const options = WindowOptions(
      size: Size(1100, 760),
      minimumSize: Size(720, 520),
      center: true,
      skipTaskbar: true,
      title: 'Emotiv Acquisition',
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setPreventClose(true);
      await windowManager.show();
      await windowManager.focus();
    });

    windowManager.addListener(this);
    _channel.setMethodCallHandler(_onNativeCall);
    _initialized = true;
  }

  Future<void> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onShowWindow':
        await showWindow();
      default:
        break;
    }
  }

  Future<void> showWindow() async {
    if (!Platform.isMacOS) return;
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> hideWindow() async {
    if (!Platform.isMacOS) return;
    await windowManager.hide();
  }

  Future<void> setTooltip(String tooltip) async {
    if (!Platform.isMacOS || !_initialized) return;
    try {
      await _channel.invokeMethod<void>('setTooltip', {'tooltip': tooltip});
    } catch (e) {
      debugPrint('MacosMenuBar setTooltip failed: $e');
    }
  }

  /// Updates the status-item tooltip from the acquisition FSM label.
  Future<void> syncFromAcquisitionState(AcquisitionState state) {
    return setTooltip('Emotiv Acquisition — ${state.label}');
  }

  @override
  void onWindowClose() {
    // Keep the process alive in the menu bar.
    hideWindow();
  }

  void dispose() {
    if (!_initialized) return;
    windowManager.removeListener(this);
    _channel.setMethodCallHandler(null);
    _initialized = false;
  }
}
