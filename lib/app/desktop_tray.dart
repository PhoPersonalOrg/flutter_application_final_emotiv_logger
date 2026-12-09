import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../acquisition/acquisition_session.dart';
import '../acquisition/ble_fsm_policy.dart';
import '../domain/acquisition_state.dart';

/// Root navigator for dialogs shown from [DesktopTrayController] (no widget context).
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// True on macOS / Windows / Linux desktop tray hosts (not web/mobile).
bool get isDesktopTrayPlatform =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

/// Windows + Linux use `tray_manager`; macOS keeps the native MethodChannel.
bool get usesPackageTray =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux);

enum _CloseAction { quit, minimizeToTray }

/// Corner-overlay tray / taskbar glyph driven by [AcquisitionState].
enum TrayIconVisual {
  recording,
  connected,
  noHeadset,
  error;

  /// Priority: recording → error/disconnect → connected → no headset.
  static TrayIconVisual fromAcquisition(AcquisitionState state) {
    if (state is AcquisitionStreaming) return TrayIconVisual.recording;
    if (state is AcquisitionFailed || state is AcquisitionReconnecting) {
      return TrayIconVisual.error;
    }
    if (state is AcquisitionConnecting || state is AcquisitionPreparing) {
      return TrayIconVisual.connected;
    }
    return TrayIconVisual.noHeadset;
  }

  String get iconKey => name;

  String assetPath({required bool flashOn}) {
    // tray_manager 0.5.x on Windows loads via LoadImage(IMAGE_ICON) — PNG
    // registers a blank tray slot; ICO is required. Linux/macOS use PNG.
    final ext = (!kIsWeb && Platform.isWindows) ? 'ico' : 'png';
    switch (this) {
      case TrayIconVisual.recording:
        return flashOn
            ? 'assets/tray_status_recording.$ext'
            : 'assets/tray_status_recording_dim.$ext';
      case TrayIconVisual.connected:
        return 'assets/tray_status_connected.$ext';
      case TrayIconVisual.noHeadset:
        return 'assets/tray_status_no_headset.$ext';
      case TrayIconVisual.error:
        return 'assets/tray_status_error.$ext';
    }
  }

  /// macOS `setStatus` key; recording flash alternates `recording` / `recordingDim`.
  String macIconKey({required bool flashOn}) {
    if (this == TrayIconVisual.recording && !flashOn) return 'recordingDim';
    return iconKey;
  }
}

/// Desktop tray / menu-bar agent: hide-on-close window + acquisition shortcuts.
///
/// macOS: native `NSStatusItem` + popover via `emotiv_logger/menubar`.
/// Windows / Linux: shared `tray_manager` context menu + `window_manager`.
class DesktopTrayController with WindowListener, TrayListener {
  DesktopTrayController._();

  static final DesktopTrayController instance = DesktopTrayController._();

  static const _channelName = 'emotiv_logger/menubar';
  static const _channel = MethodChannel(_channelName);

  static const _trayIconPng = 'assets/tray_icon.png';
  static const _trayIconIco = 'assets/tray_icon.ico';
  static const _flashPeriod = Duration(milliseconds: 500);

  static String get _trayIconFallback =>
      (!kIsWeb && Platform.isWindows) ? _trayIconIco : _trayIconPng;

  bool _initialized = false;
  AcquisitionSession? _session;
  _TrayStatus _lastStatus = const _TrayStatus.empty();
  String? _lastMenuFingerprint;
  bool _contextMenuOpen = false;
  bool _closePromptOpen = false;
  TrayIconVisual _currentVisual = TrayIconVisual.noHeadset;
  bool _flashOn = true;
  String? _lastAppliedIconPath;
  String? _lastAppliedMacIconKey;
  Timer? _flashTimer;

  /// Call once from [main] before [runApp] on desktop tray platforms.
  Future<void> ensureInitialized() async {
    if (!isDesktopTrayPlatform || _initialized) return;
    await windowManager.ensureInitialized();

    const options = WindowOptions(
      size: Size(1100, 760),
      minimumSize: Size(720, 520),
      center: true,
      title: 'Emotiv Acquisition',
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setPreventClose(true);
      if (usesPackageTray) {
        // Windows: show once so later show()/focus after hide actually map a
        // visible top-level window; then hide to tray.
        await windowManager.show(inactive: true);
        await windowManager.hide();
        await windowManager.setSkipTaskbar(true);
      } else if (Platform.isMacOS) {
        // macOS: main window is supposed to appear on launch; native
        // showMainWindow also flips activation policy to .regular.
        await windowManager.show();
        await windowManager.focus();
      } else {
        await windowManager.hide();
      }
    });

    windowManager.addListener(this);

    if (Platform.isMacOS) {
      _channel.setMethodCallHandler(_onNativeCall);
      _initialized = true;
      // Never call setSkipTaskbar on macOS — it flips NSApplication activation
      // policy and AppKit removes the status item.
      await _invokeMac('showWindow');
      await _invokeMac('ensureStatusItem');
      unawaited(_recoverMacStatusItemIfUnhealthy());
      return;
    }

    trayManager.addListener(this);
    _initialized = true;
    await _ensurePackageTray();
    await _applyPackageTrayStatus(_lastStatus, forceMenu: true);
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
    if (!_initialized) return;
    if (Platform.isMacOS) {
      await _invokeMac('showWindow');
      await windowManager.show();
      await windowManager.focus();
      return;
    }
    if (!usesPackageTray) return;
    try {
      await windowManager.setSkipTaskbar(false);
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
      // Tray → Dart is async; Windows often blocks SetForegroundWindow after
      // that hop. The always-on-top pulse forces Z-order without staying topmost.
      if (Platform.isWindows) {
        await windowManager.setAlwaysOnTop(true);
        await windowManager.setAlwaysOnTop(false);
      }
    } catch (e) {
      debugPrint('DesktopTray showWindow failed: $e');
    }
  }

  Future<void> hideWindow() async {
    if (!_initialized) return;
    if (Platform.isMacOS) {
      await windowManager.hide();
      await _invokeMac('hideWindow');
      // Recreate the menu-bar item after hide (no activation-policy churn).
      await _invokeMac('ensureStatusItem');
      return;
    }
    if (!usesPackageTray) return;
    try {
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
    } catch (e) {
      debugPrint('DesktopTray hideWindow failed: $e');
    }
  }

  Future<void> _popPackageTrayMenu() async {
    if (!usesPackageTray || !_initialized || _contextMenuOpen) return;
    _contextMenuOpen = true;
    try {
      // Win32 TrackPopupMenu needs a foreground owner or the menu never
      // appears / never dismisses (tray_manager bringAppToFront).
      if (Platform.isWindows) {
        try {
          await windowManager.focus();
        } catch (_) {}
      }
      // ignore: deprecated_member_use -- required on Windows for TrackPopupMenu
      await trayManager.popUpContextMenu(
        bringAppToFront: Platform.isWindows,
      );
    } catch (e) {
      debugPrint('DesktopTray popUpContextMenu failed: $e');
    } finally {
      _contextMenuOpen = false;
    }
  }

  Future<void> _quit() async {
    if (usesPackageTray) {
      try {
        await trayManager.destroy();
      } catch (_) {}
    }
    try {
      await windowManager.destroy();
    } catch (_) {
      exit(0);
    }
  }

  Future<void> _invokeMac(String method, [Map<String, Object?>? args]) async {
    if (!Platform.isMacOS || !_initialized) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (e) {
      debugPrint('DesktopTray macOS $method failed: $e');
    }
  }

  Future<bool> _macStatusItemHealthy() async {
    if (!Platform.isMacOS || !_initialized) return false;
    try {
      final healthy = await _channel.invokeMethod<bool>('statusItemHealthy');
      return healthy ?? false;
    } catch (e) {
      debugPrint('DesktopTray macOS statusItemHealthy failed: $e');
      return false;
    }
  }

  /// Debug-only escape hatch: if Control Center never hosts the status item,
  /// show the main window so development is not locked out.
  Future<void> _recoverMacStatusItemIfUnhealthy() async {
    if (!Platform.isMacOS || !_initialized) return;
    // Native hosting on macOS 26 often settles around ~1.5s; wait past that.
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    if (await _macStatusItemHealthy()) return;
    debugPrint('DesktopTray: macOS status item unhealthy; rebuilding');
    await _invokeMac('ensureStatusItem');
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (await _macStatusItemHealthy()) return;
    if (kDebugMode) {
      debugPrint(
        'DesktopTray: macOS status item still unhosted; showing window (debug)',
      );
      await showWindow();
    }
  }

  Future<void> _ensurePackageTray() async {
    await _applyTrayIcon(_currentVisual, flashOn: _flashOn, force: true);
  }

  void _syncTrayVisual(AcquisitionState state) {
    final visual = TrayIconVisual.fromAcquisition(state);
    final visualChanged = visual != _currentVisual;
    _currentVisual = visual;
    if (visual == TrayIconVisual.recording) {
      if (visualChanged) {
        _flashOn = true;
      }
      _flashTimer ??= Timer.periodic(_flashPeriod, (_) {
        _flashOn = !_flashOn;
        unawaited(_applyTrayIcon(_currentVisual, flashOn: _flashOn));
      });
    } else {
      _stopFlashTimer();
      _flashOn = true;
    }
    unawaited(_applyTrayIcon(visual, flashOn: _flashOn));
  }

  void _stopFlashTimer() {
    _flashTimer?.cancel();
    _flashTimer = null;
  }

  Future<void> _applyTrayIcon(
    TrayIconVisual visual, {
    required bool flashOn,
    bool force = false,
  }) async {
    if (!_initialized && !force) return;
    final assetPath = visual.assetPath(flashOn: flashOn);
    final macKey = visual.macIconKey(flashOn: flashOn);
    if (!force &&
        assetPath == _lastAppliedIconPath &&
        macKey == _lastAppliedMacIconKey) {
      return;
    }
    _lastAppliedIconPath = assetPath;
    _lastAppliedMacIconKey = macKey;

    if (Platform.isMacOS) {
      // Icon key is also sent with setStatus; this covers flash ticks alone.
      await _invokeMac('setStatusIcon', {'iconKey': macKey});
      return;
    }
    if (!usesPackageTray) return;

    Future<void> trySet(String path) async {
      await trayManager.setIcon(path);
      if (Platform.isWindows) {
        try {
          await windowManager.setIcon(path);
        } catch (e) {
          debugPrint('DesktopTray window setIcon($path) failed: $e');
        }
      }
    }

    final fallback = _trayIconFallback;
    try {
      await trySet(assetPath);
    } catch (e) {
      debugPrint('DesktopTray setIcon($assetPath) failed: $e');
      if (assetPath != fallback) {
        try {
          await trySet(fallback);
        } catch (e2) {
          debugPrint('DesktopTray setIcon($fallback) failed: $e2');
        }
      }
    }
  }

  /// Pushes a compact snapshot to the native popover or package tray menu.
  Future<void> syncFromAcquisitionState(AcquisitionState state) {
    final status = _TrayStatus.fromAcquisition(state, _session);
    _lastStatus = status;
    _syncTrayVisual(state);
    if (Platform.isMacOS) {
      return _invokeMac(
        'setStatus',
        status.toMacArgs(
          iconKey: _currentVisual.macIconKey(flashOn: _flashOn),
        ),
      );
    }
    if (usesPackageTray && _initialized) {
      return _applyPackageTrayStatus(status);
    }
    return Future<void>.value();
  }

  Future<void> _applyPackageTrayStatus(
    _TrayStatus status, {
    bool forceMenu = false,
  }) async {
    try {
      await trayManager.setToolTip(status.tooltip);
    } catch (e) {
      debugPrint('DesktopTray setToolTip failed: $e');
    }
    // Skip HMENU rebuilds on high-frequency EEG ticks — rebuilding during an
    // open TrackPopupMenu (or every packet) breaks Windows tray menus.
    final fingerprint = status.menuFingerprint;
    if (!forceMenu && fingerprint == _lastMenuFingerprint) return;
    if (_contextMenuOpen) return;
    _lastMenuFingerprint = fingerprint;
    try {
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(
              key: 'status',
              label: status.menuStatusLine,
              disabled: true,
            ),
            MenuItem.separator(),
            if (status.scanning)
              MenuItem(
                key: 'stopScan',
                label: 'Stop scan',
                onClick: (_) => unawaited(_session?.stopScan()),
              )
            else
              MenuItem(
                key: 'scan',
                label: 'Scan',
                disabled: !status.canScan,
                onClick: (_) => unawaited(_session?.startScan()),
              ),
            MenuItem(
              key: 'reconnect',
              label: status.preferredName.isEmpty
                  ? 'Reconnect'
                  : 'Reconnect (${status.preferredName})',
              disabled: !status.canReconnect,
              onClick: (_) => unawaited(_session?.reconnectPreferred()),
            ),
            MenuItem(
              key: 'stop',
              label: 'Stop',
              disabled: !status.streaming,
              onClick: (_) => unawaited(_session?.disconnect()),
            ),
            MenuItem(
              key: 'split',
              label: 'Split',
              disabled: !status.canSplit,
              onClick: (_) => unawaited(_session?.splitRecording()),
            ),
            MenuItem.separator(),
            MenuItem(
              key: 'showWindow',
              label: 'Open Window',
              onClick: (_) => unawaited(showWindow()),
            ),
            MenuItem(
              key: 'quit',
              label: 'Quit',
              onClick: (_) => unawaited(_quit()),
            ),
          ],
        ),
      );
    } catch (e) {
      debugPrint('DesktopTray setContextMenu failed: $e');
    }
  }

  @override
  void onWindowClose() {
    unawaited(_promptCloseAction());
  }

  Future<void> _promptCloseAction() async {
    if (_closePromptOpen) return;
    _closePromptOpen = true;
    try {
      // Ensure the window is up so the dialog is visible after the close click.
      if (!Platform.isMacOS) {
        try {
          await windowManager.setSkipTaskbar(false);
          await windowManager.show();
          await windowManager.focus();
        } catch (_) {}
      } else {
        try {
          await windowManager.show();
          await windowManager.focus();
        } catch (_) {}
      }

      final ctx = appNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) {
        await hideWindow();
        return;
      }

      final trayLabel = Platform.isMacOS ? 'menu bar' : 'system tray';
      final choice = await showDialog<_CloseAction>(
        context: ctx,
        barrierDismissible: true,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Close Emotiv Acquisition'),
          content: Text(
            'Keep the app running in the $trayLabel, or quit completely?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, _CloseAction.quit),
              child: const Text('Quit'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogCtx, _CloseAction.minimizeToTray),
              child: const Text('Minimize to Tray'),
            ),
          ],
        ),
      );

      switch (choice) {
        case _CloseAction.quit:
          await _quit();
        case _CloseAction.minimizeToTray:
          await hideWindow();
        case null:
          break;
      }
    } finally {
      _closePromptOpen = false;
    }
  }

  @override
  void onTrayIconMouseDown() {
    // Left-click restores the main window (Windows). Linux panels often open
    // the menu themselves and may not deliver this event.
    unawaited(showWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(_popPackageTrayMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    _contextMenuOpen = false;
    switch (menuItem.key) {
      case 'showWindow':
        unawaited(showWindow());
      case 'quit':
        unawaited(_quit());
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

  void dispose() {
    if (!_initialized) return;
    _stopFlashTimer();
    windowManager.removeListener(this);
    if (Platform.isMacOS) {
      _channel.setMethodCallHandler(null);
    }
    if (usesPackageTray) {
      trayManager.removeListener(this);
      unawaited(trayManager.destroy());
    }
    _initialized = false;
  }
}

class _TrayStatus {
  const _TrayStatus({
    required this.label,
    required this.deviceName,
    required this.battery,
    required this.eegHz,
    required this.eegPackets,
    required this.sessionFolder,
    required this.canScan,
    required this.scanning,
    required this.streaming,
    required this.canSplit,
    required this.canReconnect,
    required this.preferredName,
  });

  const _TrayStatus.empty()
      : label = 'Idle',
        deviceName = '',
        battery = null,
        eegHz = 0,
        eegPackets = 0,
        sessionFolder = '',
        canScan = false,
        scanning = false,
        streaming = false,
        canSplit = false,
        canReconnect = false,
        preferredName = '';

  factory _TrayStatus.fromAcquisition(
    AcquisitionState state,
    AcquisitionSession? session,
  ) {
    final health = state.health;
    final scanning = state is AcquisitionScanning && state.active;
    final streaming = state is AcquisitionStreaming ||
        state is AcquisitionPreparing ||
        state is AcquisitionConnecting ||
        state is AcquisitionReconnecting;
    final canScan = BleFsmPolicy.canStartScan(state);
    final preferred = session?.preferredDeviceName ?? '';
    final folder = health.csvSessionPath;
    final deviceName = switch (state) {
      AcquisitionStreaming(:final deviceName) => deviceName,
      AcquisitionPreparing(:final deviceName) => deviceName,
      AcquisitionConnecting(:final deviceName) => deviceName,
      AcquisitionReconnecting(:final deviceName) => deviceName,
      AcquisitionStopping(:final deviceName) => deviceName,
      _ => preferred,
    };
    return _TrayStatus(
      label: state.label,
      deviceName: deviceName,
      battery: health.batteryPercent,
      eegHz: health.eegHz,
      eegPackets: health.eegPackets,
      sessionFolder: folder == null || folder.isEmpty ? '' : p.basename(folder),
      canScan: canScan,
      scanning: scanning,
      streaming: streaming,
      canSplit: BleFsmPolicy.canSplit(state),
      canReconnect: canScan && preferred.isNotEmpty,
      preferredName: preferred,
    );
  }

  final String label;
  final String deviceName;
  final int? battery;
  final double eegHz;
  final int eegPackets;
  final String sessionFolder;
  final bool canScan;
  final bool scanning;
  final bool streaming;
  final bool canSplit;
  final bool canReconnect;
  final String preferredName;

  String get menuStatusLine {
    final bits = <String>[label];
    if (deviceName.isNotEmpty) bits.add(deviceName);
    if (eegHz > 0) bits.add('${eegHz.toStringAsFixed(0)} Hz');
    return bits.join(' · ');
  }

  /// Fields that change the tray context menu (exclude high-frequency Hz).
  String get menuFingerprint => [
        label,
        deviceName,
        canScan,
        scanning,
        streaming,
        canSplit,
        canReconnect,
        preferredName,
        sessionFolder,
      ].join('|');

  String get tooltip {
    final bits = <String>['Emotiv Acquisition', label];
    if (deviceName.isNotEmpty) bits.add(deviceName);
    if (battery != null) bits.add('Bat $battery%');
    if (eegHz > 0) bits.add('${eegHz.toStringAsFixed(0)} Hz');
    if (sessionFolder.isNotEmpty) bits.add(sessionFolder);
    return bits.join(' — ');
  }

  Map<String, Object?> toMacArgs({String? iconKey}) => {
        'label': label,
        'deviceName': deviceName,
        'battery': battery,
        'eegHz': eegHz,
        'eegPackets': eegPackets,
        'sessionFolder': sessionFolder,
        'canScan': canScan,
        'scanning': scanning,
        'streaming': streaming,
        'canSplit': canSplit,
        'canReconnect': canReconnect,
        'preferredName': preferredName,
        'iconKey': ?iconKey,
      };
}
