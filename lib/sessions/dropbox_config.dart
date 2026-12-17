import 'package:flutter/foundation.dart';

/// Dropbox App key / client id from `--dart-define` (usually `.env`).
///
/// Debug and Profile (the side-by-side DEV install) use
/// `DROPBOX_DEV_APP_KEY` / `DROPBOX_DEV_CLIENT_ID`. Release uses
/// `DROPBOX_APP_KEY` / `DROPBOX_CLIENT_ID`.
///
/// Both apps are App-folder scoped. Upload paths are relative to that
/// folder, the same way for DEV and release.
///
/// The iOS URL scheme is `db-$(DROPBOX_APP_KEY)` from the matching xcconfig
/// (Debug/Profile = dev key, Release = prod key). Those values must stay
/// equal to the `.env` keys. Android registers both schemes.
///
/// Dev builds do not fall back to the prod key: the URL scheme is the dev
/// key, and a mismatch makes Connect time out.
class DropboxConfig {
  DropboxConfig._();

  static const _releaseAppKey = String.fromEnvironment(
    'DROPBOX_APP_KEY',
    defaultValue: '',
  );

  static const _devAppKey = String.fromEnvironment(
    'DROPBOX_DEV_APP_KEY',
    defaultValue: '',
  );

  static const _releaseClientId = String.fromEnvironment(
    'DROPBOX_CLIENT_ID',
    defaultValue: 'emotiv-logger',
  );

  static const _devClientId = String.fromEnvironment(
    'DROPBOX_DEV_CLIENT_ID',
    defaultValue: 'emotiv-logger-dev',
  );

  static const appKey = kReleaseMode ? _releaseAppKey : _devAppKey;

  static const clientId = kReleaseMode ? _releaseClientId : _devClientId;

  /// Dart-define name for [appKey] in this build. The iOS xcconfig setting
  /// is always `DROPBOX_APP_KEY`; its value must equal this define.
  static const appKeyDefineName =
      kReleaseMode ? 'DROPBOX_APP_KEY' : 'DROPBOX_DEV_APP_KEY';

  static bool get isConfigured => appKey.trim().isNotEmpty;
}
