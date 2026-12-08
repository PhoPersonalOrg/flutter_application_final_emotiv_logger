import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../acquisition/acquisition_session.dart';
import '../acquisition/ble_fsm_policy.dart';
import '../domain/acquisition_state.dart';

/// macOS menu-bar status item + hide-on-close window lifecycle.
class MacosMenuBarController with WindowListener {
  MacosMenuBarController._();

  static final MacosMenuBarController instance = MacosMenuBarController._();

  static const _channelName = 'emotiv_logger/menubar';
  static const _channel = MethodChannel(_channelName);

  bool _initialized = false;
  AcquisitionSession? _session;

  /// Call once from [main] on macOS before [runApp].
  Future<void> ensureInitialized() async {
    if (!Platform.isMacOS || _initialized) return;
    await windowManager.ensureInitialized();

    const options = WindowOptions(
      size: Size(1100, 760),
      minimumSize: Size(720, 520),
      center: true,
      title: 'Emotiv Acquisition',
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setPreventClose(true);
      await windowManager.hide();
    });

    windowManager.addListener(this);
    _channel.setMethodCallHandler(_onNativeCall);
    _initialized = true;
    // Never call setSkipTaskbar — it flips NSApplication activation policy and
    // AppKit removes the status item. Native show/hide owns Dock policy.
    // Only ask native to create the item if it is missing — do not thrash.
    await _invoke('ensureStatusItem');
  }

  void attachSession(AcquisitionSession session) {
    _session = session;
    unawaited(syncFromAcquisitionState(session.state));
  }

  Future<void> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onShowWindow':
        await showWindow();
      case 'scan':
        unawaited(_session?.startScan());
      case 'stopScan':
        unawaited(_session?.stopScan());
      case 'reconnect':
        unawaited(_session?.reconnectPreferred());
      case 'stop':
        unawaited(_session?.disconnect());
      case 'split':
        unawaited(_session?.splitRecording());
      default:
        break;
    }
  }

  Future<void> showWindow() async {
    if (!Platform.isMacOS) return;
    await _invoke('showWindow');
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> hideWindow() async {
    if (!Platform.isMacOS) return;
    await windowManager.hide();
    // Native only flips accessory←regular when currently .regular.
    await _invoke('hideWindow');
  }

  Future<void> _invoke(String method, [Map<String, Object?>? args]) async {
    if (!Platform.isMacOS || !_initialized) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (e) {
      debugPrint('MacosMenuBar $method failed: $e');
    }
  }

  /// Pushes a compact snapshot to the native popover.
  Future<void> syncFromAcquisitionState(AcquisitionState state) {
    final session = _session;
    final health = state.health;
    final scanning = state is AcquisitionScanning && state.active;
    final streaming = state is AcquisitionStreaming ||
        state is AcquisitionPreparing ||
        state is AcquisitionConnecting ||
        state is AcquisitionReconnecting;
    final canScan = BleFsmPolicy.canStartScan(state);
    final preferred = session?.preferredDeviceName ?? '';
    final folder = health.csvSessionPath;
    return _invoke('setStatus', {
      'label': state.label,
      'deviceName': switch (state) {
        AcquisitionStreaming(:final deviceName) => deviceName,
        AcquisitionPreparing(:final deviceName) => deviceName,
        AcquisitionConnecting(:final deviceName) => deviceName,
        AcquisitionReconnecting(:final deviceName) => deviceName,
        AcquisitionStopping(:final deviceName) => deviceName,
        _ => preferred,
      },
      'battery': health.batteryPercent,
      'eegHz': health.eegHz,
      'eegPackets': health.eegPackets,
      'sessionFolder': folder == null || folder.isEmpty ? '' : p.basename(folder),
      'canScan': canScan,
      'scanning': scanning,
      'streaming': streaming,
      'canSplit': BleFsmPolicy.canSplit(state),
      'canReconnect': canScan && preferred.isNotEmpty,
      'preferredName': preferred,
    });
  }

  @override
  void onWindowClose() {
    unawaited(hideWindow());
  }

  void dispose() {
    if (!_initialized) return;
    windowManager.removeListener(this);
    _channel.setMethodCallHandler(null);
    _initialized = false;
  }
}
