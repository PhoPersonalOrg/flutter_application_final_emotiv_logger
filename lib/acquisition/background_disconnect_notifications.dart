import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Local notification presenter for background headset disconnect alerts.
class BackgroundDisconnectNotifications {
  BackgroundDisconnectNotifications({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static final BackgroundDisconnectNotifications instance =
      BackgroundDisconnectNotifications();

  static const int notificationId = 4201;
  static const String androidChannelId = 'emotiv_disconnect';
  static const String androidChannelName = 'Headset disconnect';
  static const String title = 'Headset disconnected';
  static const String body =
      'No link for 3+ seconds — open the app to check reconnect.';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  /// Initializes the plugin once (safe to call repeatedly).
  Future<void> ensureInitialized() async {
    if (_initialized) return;
    if (kIsWeb) {
      _initialized = true;
      return;
    }

    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    final linux = LinuxInitializationSettings(
      defaultActionName: 'Open',
      defaultIcon: AssetsLinuxIcon('assets/tray_icon.png'),
    );
    const windows = WindowsInitializationSettings(
      appName: 'Emotiv Acquisition',
      appUserModelId: 'PhoHale.EmotivAcquisition.Logger',
      // Stable activation GUID for toast callbacks (do not regenerate).
      guid: 'a7c3e91f-4b2d-4e8a-9f16-2d5c8b1a0e74',
    );
    await _plugin.initialize(
      settings: InitializationSettings(
        android: android,
        iOS: darwin,
        macOS: darwin,
        linux: linux,
        windows: windows,
      ),
    );
    _initialized = true;
  }

  /// Requests notification permission (call after UI is up, not from [main]).
  ///
  /// Uses the plugin APIs so iOS works even when CocoaPods omitted
  /// `PERMISSION_NOTIFICATIONS` for `permission_handler`.
  Future<void> requestPermissions() async {
    if (!_supportsPlatform) return;
    await ensureInitialized();
    if (Platform.isIOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } else if (Platform.isMacOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } else if (Platform.isAndroid) {
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    }
  }

  /// Shows the disconnect alert (mobile + desktop tray hosts).
  Future<void> showDisconnected() async {
    if (!_supportsPlatform) return;
    await ensureInitialized();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        androidChannelId,
        androidChannelName,
        channelDescription:
            'Alerts when the Emotiv headset stays disconnected in the background.',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.error,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
      macOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
      linux: LinuxNotificationDetails(),
      windows: WindowsNotificationDetails(),
    );
    await _plugin.show(
      id: notificationId,
      title: title,
      body: body,
      notificationDetails: details,
      payload: 'headset_disconnected',
    );
  }

  /// Removes the disconnect alert if present.
  Future<void> dismiss() async {
    if (!_supportsPlatform) return;
    if (!_initialized) return;
    await _plugin.cancel(id: notificationId);
  }

  bool get _supportsPlatform {
    if (kIsWeb) return false;
    return Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.isWindows ||
        Platform.isLinux;
  }
}
