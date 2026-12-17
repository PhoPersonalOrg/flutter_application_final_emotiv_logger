import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../decode/crypto_codec.dart';
import 'save_directory_access.dart';
import 'save_directory_policy.dart';

enum NetworkProtocol { udp, tcp }

extension NetworkProtocolX on NetworkProtocol {
  String get storageValue => name;

  static NetworkProtocol fromStorage(String? raw) {
    return switch (raw) {
      'tcp' => NetworkProtocol.tcp,
      _ => NetworkProtocol.udp,
    };
  }
}

/// Persisted application settings.
class AppSettings {
  const AppSettings({
    this.saveDirectory,
    this.lslEnabled = true,
    this.xdfEnabled = true,
    this.hostname = defaultHostname,
    this.headbandPosition = HeadbandPosition.top,
    this.useNetworkStream = false,
    this.networkHost = defaultHost,
    this.networkPort = defaultPort,
    this.networkProtocol = NetworkProtocol.udp,
    this.preferredDeviceId,
    this.preferredDeviceName,
    this.dropboxLiveSync = false,
    this.dropboxRemoteRoot = defaultDropboxRemoteRoot,
    this.livePlotsEnabled = true,
  });

  final String? saveDirectory;
  /// In-process LSL outlets. On for a fresh install in dev and release.
  final bool lslEnabled;

  /// Write LabRecorder-compatible `recording.xdf` into the session folder.
  /// On for a fresh install in dev and release.
  final bool xdfEnabled;

  /// Label advertised as the LSL outlet hostname (when supported).
  final String hostname;

  /// Physical EPOC X headband mounting orientation (`"top"` default vs `"back"`).
  final HeadbandPosition headbandPosition;

  final bool useNetworkStream;
  final String networkHost;
  final int networkPort;
  final NetworkProtocol networkProtocol;

  /// Last successfully connected headset (for one-tap reconnect).
  final String? preferredDeviceId;
  final String? preferredDeviceName;

  /// Live Dropbox sync while recording (commits on Stop). Default on.
  final bool dropboxLiveSync;

  /// Folder under the Dropbox App Folder (e.g. `EmotivSessions`).
  final String dropboxRemoteRoot;

  /// User kill switch for live EEG/CQ plots (hub UI drain + painters).
  ///
  /// On for a fresh install in dev and release. Acquisition and CSV/XDF/LSL
  /// continue when this is false. Also gated by
  /// `AcquisitionFeatureFlags.livePlots` (see `lib/plot/plot_isolation.dart`).
  final bool livePlotsEnabled;

  /// Mobile default kept for const [AppSettings] / tests.
  static const String defaultHostname = 'iPhone';

  /// Legacy OS-label defaults persisted before real hostname resolution.
  static const String _legacyMacHostname = 'Mac';
  static const String _legacyWindowsHostname = 'Windows';
  static const String _legacyLinuxHostname = 'Linux';

  /// Platform-aware LSL hostname used when prefs have no stored value.
  ///
  /// On desktop, prefers [Platform.localHostname]; falls back to the old
  /// OS labels if lookup fails. Mobile keeps [defaultHostname].
  static String get platformDefaultHostname {
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      try {
        final host = Platform.localHostname.trim();
        if (host.isNotEmpty && host != 'localhost') return host;
      } catch (_) {}
      if (Platform.isMacOS) return _legacyMacHostname;
      if (Platform.isWindows) return _legacyWindowsHostname;
      return _legacyLinuxHostname;
    }
    return defaultHostname;
  }

  /// True when [raw] is the pre-hostname-migration OS label for this platform.
  static bool isLegacyPlatformHostname(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return false;
    if (Platform.isMacOS) return value == _legacyMacHostname;
    if (Platform.isWindows) return value == _legacyWindowsHostname;
    if (Platform.isLinux) return value == _legacyLinuxHostname;
    return false;
  }

  static const String defaultHost = 'apogee.tailc8d2c6.ts.net';
  static const int defaultPort = 9878;
  static const String defaultDropboxRemoteRoot = 'EmotivSessions';

  AppSettings copyWith({
    String? saveDirectory,
    bool clearSaveDirectory = false,
    bool? lslEnabled,
    bool? xdfEnabled,
    String? hostname,
    HeadbandPosition? headbandPosition,
    bool? useNetworkStream,
    String? networkHost,
    int? networkPort,
    NetworkProtocol? networkProtocol,
    String? preferredDeviceId,
    String? preferredDeviceName,
    bool clearPreferredDevice = false,
    bool? dropboxLiveSync,
    String? dropboxRemoteRoot,
    bool? livePlotsEnabled,
  }) {
    return AppSettings(
      saveDirectory: clearSaveDirectory
          ? null
          : (saveDirectory ?? this.saveDirectory),
      lslEnabled: lslEnabled ?? this.lslEnabled,
      xdfEnabled: xdfEnabled ?? this.xdfEnabled,
      hostname: hostname ?? this.hostname,
      headbandPosition: headbandPosition ?? this.headbandPosition,
      useNetworkStream: useNetworkStream ?? this.useNetworkStream,
      networkHost: networkHost ?? this.networkHost,
      networkPort: networkPort ?? this.networkPort,
      networkProtocol: networkProtocol ?? this.networkProtocol,
      preferredDeviceId: clearPreferredDevice
          ? null
          : (preferredDeviceId ?? this.preferredDeviceId),
      preferredDeviceName: clearPreferredDevice
          ? null
          : (preferredDeviceName ?? this.preferredDeviceName),
      dropboxLiveSync: dropboxLiveSync ?? this.dropboxLiveSync,
      dropboxRemoteRoot: dropboxRemoteRoot ?? this.dropboxRemoteRoot,
      livePlotsEnabled: livePlotsEnabled ?? this.livePlotsEnabled,
    );
  }
}

class AppSettingsRepository {
  static const _prefix = 'acq.v1.';
  static const _saveDirectoryKey = '${_prefix}saveDirectory';
  static const _lslEnabledKey = '${_prefix}lslEnabled';
  static const _xdfEnabledKey = '${_prefix}xdfEnabled';
  static const _hostnameKey = '${_prefix}hostname';
  static const _headbandPositionKey = '${_prefix}headbandPosition';
  static const _useNetworkStreamKey = '${_prefix}useNetworkStream';
  static const _networkHostKey = '${_prefix}networkHost';
  static const _networkPortKey = '${_prefix}networkPort';
  static const _networkProtocolKey = '${_prefix}networkProtocol';
  static const _preferredDeviceIdKey = '${_prefix}preferredDeviceId';
  static const _preferredDeviceNameKey = '${_prefix}preferredDeviceName';
  static const _dropboxLiveSyncKey = '${_prefix}dropboxLiveSync';
  static const _dropboxAutoUploadKey = '${_prefix}dropboxAutoUpload';
  static const _dropboxRemoteRootKey = '${_prefix}dropboxRemoteRoot';
  static const _livePlotsEnabledKey = '${_prefix}livePlotsEnabled';

  /// Set once LSL, XDF, and live plots have been defaulted on.
  ///
  /// Installs that saved the old off default (dev and release have separate
  /// preference stores on iOS) flip these three on the next launch. Later
  /// saves keep whatever the user chose.
  static const _captureDefaultsOnKey = '${_prefix}captureDefaultsOn';

  /// Resolves live-sync flag: new key, else migrate legacy auto-upload, else off.
  static bool resolveDropboxLiveSync(SharedPreferences prefs) {
    if (prefs.containsKey(_dropboxLiveSyncKey)) {
      return prefs.getBool(_dropboxLiveSyncKey) ?? false;
    }
    if (prefs.containsKey(_dropboxAutoUploadKey)) {
      return prefs.getBool(_dropboxAutoUploadKey) ?? false;
    }
    return false;
  }

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    var saveDirectory = prefs.getString(_saveDirectoryKey);
    if (Platform.isIOS && saveDirectory != null) {
      await prefs.remove(_saveDirectoryKey);
      saveDirectory = null;
    }
    saveDirectory = effectiveSaveDirectory(saveDirectory);
    if (Platform.isMacOS && saveDirectory != null) {
      saveDirectory = await SaveDirectoryAccess.ensureAccess(saveDirectory);
    }
    final hostnameRaw = prefs.getString(_hostnameKey)?.trim();
    final usePlatformDefault = hostnameRaw == null ||
        hostnameRaw.isEmpty ||
        AppSettings.isLegacyPlatformHostname(hostnameRaw);
    var lslEnabled = prefs.getBool(_lslEnabledKey) ?? true;
    var xdfEnabled = prefs.getBool(_xdfEnabledKey) ?? true;
    var livePlotsEnabled = prefs.getBool(_livePlotsEnabledKey) ?? true;
    if (prefs.getBool(_captureDefaultsOnKey) != true) {
      lslEnabled = true;
      xdfEnabled = true;
      livePlotsEnabled = true;
      await prefs.setBool(_lslEnabledKey, true);
      await prefs.setBool(_xdfEnabledKey, true);
      await prefs.setBool(_livePlotsEnabledKey, true);
      await prefs.setBool(_captureDefaultsOnKey, true);
    }
    return AppSettings(
      saveDirectory: saveDirectory,
      lslEnabled: lslEnabled,
      xdfEnabled: xdfEnabled,
      hostname: usePlatformDefault
          ? AppSettings.platformDefaultHostname
          : hostnameRaw,
      headbandPosition: HeadbandPositionX.fromStorage(
        prefs.getString(_headbandPositionKey),
      ),
      useNetworkStream: prefs.getBool(_useNetworkStreamKey) ?? false,
      networkHost: prefs.getString(_networkHostKey) ?? AppSettings.defaultHost,
      networkPort: prefs.getInt(_networkPortKey) ?? AppSettings.defaultPort,
      networkProtocol: NetworkProtocolX.fromStorage(
        prefs.getString(_networkProtocolKey),
      ),
      preferredDeviceId: prefs.getString(_preferredDeviceIdKey),
      preferredDeviceName: prefs.getString(_preferredDeviceNameKey),
      dropboxLiveSync: resolveDropboxLiveSync(prefs),
      dropboxRemoteRoot: prefs.getString(_dropboxRemoteRootKey) ??
          AppSettings.defaultDropboxRemoteRoot,
      livePlotsEnabled: livePlotsEnabled,
    );
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final saveDirectory = effectiveSaveDirectory(settings.saveDirectory);
    if (saveDirectory != null) {
      await prefs.setString(_saveDirectoryKey, saveDirectory);
    } else {
      await prefs.remove(_saveDirectoryKey);
      if (Platform.isMacOS) {
        await SaveDirectoryAccess.clearBookmark();
      }
    }
    await prefs.setBool(_lslEnabledKey, settings.lslEnabled);
    await prefs.setBool(_xdfEnabledKey, settings.xdfEnabled);
    await prefs.setString(
      _hostnameKey,
      settings.hostname.trim().isEmpty
          ? AppSettings.platformDefaultHostname
          : settings.hostname.trim(),
    );
    await prefs.setString(
      _headbandPositionKey,
      settings.headbandPosition.storageValue,
    );
    await prefs.setBool(_useNetworkStreamKey, settings.useNetworkStream);
    await prefs.setString(_networkHostKey, settings.networkHost);
    await prefs.setInt(_networkPortKey, settings.networkPort);
    await prefs.setString(
      _networkProtocolKey,
      settings.networkProtocol.storageValue,
    );
    if (settings.preferredDeviceId != null) {
      await prefs.setString(
        _preferredDeviceIdKey,
        settings.preferredDeviceId!,
      );
    } else {
      await prefs.remove(_preferredDeviceIdKey);
    }
    if (settings.preferredDeviceName != null) {
      await prefs.setString(
        _preferredDeviceNameKey,
        settings.preferredDeviceName!,
      );
    } else {
      await prefs.remove(_preferredDeviceNameKey);
    }
    await prefs.setBool(_dropboxLiveSyncKey, settings.dropboxLiveSync);
    await prefs.setString(
      _dropboxRemoteRootKey,
      settings.dropboxRemoteRoot.trim().isEmpty
          ? AppSettings.defaultDropboxRemoteRoot
          : settings.dropboxRemoteRoot.trim(),
    );
    await prefs.setBool(_livePlotsEnabledKey, settings.livePlotsEnabled);
    await prefs.setBool(_captureDefaultsOnKey, true);
  }
}
