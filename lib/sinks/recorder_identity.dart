import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Host / recorder identity written into `session.json`.
class RecorderIdentity {
  const RecorderIdentity({
    required this.deviceId,
    required this.appVersionName,
    this.gps,
    this.gpsStatus,
  });

  /// On iOS: model class (e.g. `iPhone`, `iPad`). Elsewhere: hostname /
  /// computer name when available.
  final String deviceId;

  /// Flutter `version` name from pubspec / platform (e.g. `1.0.1`).
  final String appVersionName;

  /// One-shot GPS fix at session start, when available.
  final Map<String, Object?>? gps;

  /// Why [gps] is null: `ok`, `denied`, `disabled`, `timeout`, `unavailable`,
  /// or `pending` while a background fix is still in flight.
  final String? gpsStatus;
}

/// Fast host/version lookup for session open — never touches location APIs.
Future<RecorderIdentity> resolveRecorderHostIdentity() async {
  final versionName = await _appVersionName();
  final deviceId = await _recorderDeviceId();
  return RecorderIdentity(
    deviceId: deviceId,
    appVersionName: versionName,
    gpsStatus: 'pending',
  );
}

/// Resolves recorder `device_id`, app version, and optional GPS for session meta.
///
/// Prefer [resolveRecorderHostIdentity] on the acquisition prepare path, then
/// [tryCaptureGps] in the background — GPS must not gate Streaming.
Future<RecorderIdentity> resolveRecorderIdentity({
  Duration gpsTimeout = const Duration(seconds: 4),
  bool includeGps = true,
}) async {
  final host = await resolveRecorderHostIdentity();
  if (!includeGps) return host;
  final gpsResult = await tryCaptureGps(timeout: gpsTimeout);
  return RecorderIdentity(
    deviceId: host.deviceId,
    appVersionName: host.appVersionName,
    gps: gpsResult.gps,
    gpsStatus: gpsResult.status,
  );
}

/// Result of a best-effort GPS capture for `session.json`.
class GpsCaptureResult {
  const GpsCaptureResult({this.gps, required this.status});
  final Map<String, Object?>? gps;
  final String status;
}

/// Best-effort single GPS fix. Never throws.
///
/// Does **not** present the system location permission sheet — that dialog
/// has no timeout and would pin acquisition on "Preparing". Capture only when
/// already authorized; otherwise report `denied`.
Future<GpsCaptureResult> tryCaptureGps({
  Duration timeout = const Duration(seconds: 4),
}) async {
  try {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled()
        .timeout(timeout);
    if (!serviceEnabled) {
      return const GpsCaptureResult(status: 'disabled');
    }

    final permission =
        await Geolocator.checkPermission().timeout(timeout);
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        permission == LocationPermission.unableToDetermine) {
      return const GpsCaptureResult(status: 'denied');
    }

    final position = await Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: timeout,
      ),
    ).timeout(timeout);
    return GpsCaptureResult(
      status: 'ok',
      gps: {
        'latitude': position.latitude,
        'longitude': position.longitude,
        'altitude_m': position.altitude,
        'accuracy_m': position.accuracy,
        'capturedAt': DateTime.now().toIso8601String(),
      },
    );
  } on TimeoutException {
    return const GpsCaptureResult(status: 'timeout');
  } catch (_) {
    return const GpsCaptureResult(status: 'unavailable');
  }
}

Future<String> _appVersionName() async {
  try {
    final info = await PackageInfo.fromPlatform();
    if (info.version.isNotEmpty) return info.version;
  } catch (_) {}
  return 'unknown';
}

Future<String> _recorderDeviceId() async {
  final plugin = DeviceInfoPlugin();
  try {
    if (Platform.isIOS) {
      final ios = await plugin.iosInfo;
      final model = ios.model.trim();
      if (model.isNotEmpty) return model;
      return 'iPhone';
    }
    if (Platform.isMacOS) {
      final mac = await plugin.macOsInfo;
      final name = mac.computerName.trim();
      if (name.isNotEmpty) return name;
    } else if (Platform.isWindows) {
      final win = await plugin.windowsInfo;
      final name = win.computerName.trim();
      if (name.isNotEmpty) return name;
    } else if (Platform.isLinux) {
      final linux = await plugin.linuxInfo;
      final pretty = linux.prettyName.trim();
      if (pretty.isNotEmpty) {
        final host = _localHostnameOrNull();
        if (host != null) return host;
        return pretty;
      }
    } else if (Platform.isAndroid) {
      final host = _localHostnameOrNull();
      if (host != null) return host;
      final android = await plugin.androidInfo;
      final model = android.model.trim();
      if (model.isNotEmpty) return model;
    }
  } catch (_) {}

  final host = _localHostnameOrNull();
  if (host != null) return host;
  return Platform.operatingSystem;
}

String? _localHostnameOrNull() {
  try {
    final host = Platform.localHostname.trim();
    if (host.isEmpty || host == 'localhost') return null;
    return host;
  } catch (_) {
    return null;
  }
}
