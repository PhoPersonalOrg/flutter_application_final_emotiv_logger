import 'dart:io';

import 'package:dropbox_client/dropbox_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import 'dropbox_background_upload.dart';
import 'dropbox_config.dart';
import 'session_transfer.dart';

typedef DropboxRawUploadFn = Future<void> Function(
    String localFilePath,
    String remotePath,
    void Function(int bytesSent, int bytesTotal) onProgress,
);

/// Injected batch uploader used by tests; production uses [DropboxBackgroundUploader].
typedef DropboxPendingBatchUploader = Future<List<TransferItemFailure>> Function({
  required List<DropboxPendingFile> files,
  TransferProgressCallback? onProgress,
  bool Function()? isCancelled,
});

/// Dropbox App Folder auth + session upload (PKCE, no app secret).
///
/// Local session files are strictly read-only and always kept on device.
/// On iOS/Android, finished-session batch uploads use native background
/// URLSession / WorkManager transfers so they continue under lock.
class DropboxSync {
  DropboxSync({
    FlutterSecureStorage? secureStorage,
    DropboxRawUploadFn? rawUpload,
    Future<void> Function()? ensureReadyOverride,
    DropboxPendingBatchUploader? backgroundBatchUploader,
    DropboxBackgroundUploader? backgroundUploader,
    Future<Map<String, int>> Function(String remoteSession)? remoteFileSizes,
  })  : _secure = secureStorage ??
            const FlutterSecureStorage(aOptions: AndroidOptions()),
        _rawUpload = rawUpload,
        _ensureReadyOverride = ensureReadyOverride,
        _backgroundBatchUploader = backgroundBatchUploader,
        _backgroundUploader = backgroundUploader,
        _remoteFileSizesOverride = remoteFileSizes;

  final FlutterSecureStorage _secure;
  final DropboxRawUploadFn? _rawUpload;
  final Future<void> Function()? _ensureReadyOverride;
  final DropboxPendingBatchUploader? _backgroundBatchUploader;
  final DropboxBackgroundUploader? _backgroundUploader;
  final Future<Map<String, int>> Function(String remoteSession)?
      _remoteFileSizesOverride;

  static const _credentialsKey = 'acq.v1.dropbox.pkceCredentials';
  static const defaultRemoteRoot = 'EmotivSessions';

  static bool _initialized = false;
  String? lastError;

  /// `dropbox_client` ships Android/iOS only — skip on desktop.
  static bool get isSupported => Platform.isAndroid || Platform.isIOS;

  static Future<void> initIfConfigured() async {
    if (!DropboxConfig.isConfigured || _initialized || !isSupported) return;
    await Dropbox.init(DropboxConfig.clientId, DropboxConfig.appKey);
    _initialized = true;
  }

  void _requireConfigured() {
    if (!isSupported) {
      throw StateError(
        'Dropbox sync is only available on Android and iOS '
        '(dropbox_client has no Windows/desktop plugin).',
      );
    }
    if (!DropboxConfig.isConfigured) {
      throw StateError(
        'Dropbox app key missing. Rebuild with '
        '--dart-define=${DropboxConfig.appKeyDefineName}=<key> and set the '
        'db-<key> URL scheme (see README).',
      );
    }
  }

  Future<bool> isLinked() async {
    if (!isSupported || !DropboxConfig.isConfigured) return false;
    await initIfConfigured();
    final live = await Dropbox.getCredentials();
    if (live != null && live.isNotEmpty) {
      await _secure.write(key: _credentialsKey, value: live);
      return true;
    }
    final stored = await _secure.read(key: _credentialsKey);
    if (stored == null || stored.isEmpty) return false;
    try {
      await Dropbox.authorizeWithCredentials(stored);
      final again = await Dropbox.getCredentials();
      return again != null && again.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Interactive PKCE authorize; persists credentials on success.
  ///
  /// [Dropbox.authorizePKCE] only launches the Dropbox app / browser and
  /// returns immediately. Credentials appear after the `db-*://` redirect is
  /// handled natively, so we poll until linked or timed out.
  Future<void> connect({
    Duration timeout = const Duration(minutes: 2),
  }) async {
    _requireConfigured();
    await initIfConfigured();
    lastError = null;

    // Already authorized (e.g. prior session / redirect already processed).
    final existing = await Dropbox.getCredentials();
    if (existing != null && existing.isNotEmpty) {
      await _secure.write(key: _credentialsKey, value: existing);
      return;
    }

    await Dropbox.authorizePKCE();

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final credentials = await Dropbox.getCredentials();
      if (credentials != null && credentials.isNotEmpty) {
        await _secure.write(key: _credentialsKey, value: credentials);
        return;
      }
    }
    throw StateError(
      'Dropbox authorization timed out. Confirm the db-<app-key> URL scheme '
      'matches ${DropboxConfig.appKeyDefineName} and try Connect again.',
    );
  }

  Future<void> unlink() async {
    lastError = null;
    try {
      await Dropbox.unlink();
    } catch (_) {}
    await _secure.delete(key: _credentialsKey);
  }

  Future<void> ensureAuthorized() async {
    _requireConfigured();
    await initIfConfigured();
    if (await isLinked()) return;
    await connect();
  }

  /// Ensures existing stored credentials are active without opening interactive
  /// browser PKCE flows during background uploads.
  Future<void> _ensureBackgroundReady() async {
    if (_ensureReadyOverride != null) {
      await _ensureReadyOverride();
      return;
    }
    _requireConfigured();
    await initIfConfigured();
    if (!await isLinked()) {
      throw StateError('Dropbox not linked (connect Dropbox in Settings)');
    }
  }

  /// Uploads one local `session_*` directory under the App Folder, continuing
  /// across remaining files if an error occurs and keeping local files intact.
  Future<BatchTransferReport> uploadSession(
    String localSessionDir, {
    String remoteRoot = defaultRemoteRoot,
    TransferProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) {
    return uploadSessions(
      [localSessionDir],
      remoteRoot: remoteRoot,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  /// Uploads several sessions, continuing across remaining files and sessions
  /// when errors occur and never deleting local files.
  ///
  /// On iOS/Android (unless a [DropboxRawUploadFn] test override is set), all
  /// pending files are enqueued as native background uploads so the OS can
  /// finish the batch while the app is locked or suspended.
  Future<BatchTransferReport> uploadSessions(
    List<String> sessionPaths, {
    String remoteRoot = defaultRemoteRoot,
    TransferProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    final useBackground = _rawUpload == null &&
        (_backgroundBatchUploader != null ||
            _backgroundUploader != null ||
            Platform.isIOS ||
            Platform.isAndroid);
    final report = useBackground
        ? await _uploadSessionsBackground(
            sessionPaths,
            remoteRoot: remoteRoot,
            onProgress: onProgress,
            isCancelled: isCancelled,
          )
        : await _uploadSessionsSequential(
            sessionPaths,
            remoteRoot: remoteRoot,
            onProgress: onProgress,
            isCancelled: isCancelled,
          );
    lastError = report.hasFailures ? report.failures.first.label : null;
    return report;
  }

  Future<BatchTransferReport> _uploadSessionsSequential(
    List<String> sessionPaths, {
    required String remoteRoot,
    TransferProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) {
    final adapter = _DropboxBatchAdapter(
      ensureReady: _ensureBackgroundReady,
      remoteRoot: _normalizeRemoteRoot(remoteRoot),
      rawUpload: _rawUpload ?? _defaultDropboxUpload,
      remoteFileSizesFn: _remoteFileSizesOverride,
    );
    return SessionTransfer.runResilientBatch(
      destinationLabel: 'Dropbox',
      sessionPaths: sessionPaths,
      adapter: adapter,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  /// Plans the batch (list + skip-by-size), then enqueues every pending file
  /// as a native background upload so iOS can continue under lock.
  Future<BatchTransferReport> _uploadSessionsBackground(
    List<String> sessionPaths, {
    required String remoteRoot,
    TransferProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    final root = _normalizeRemoteRoot(remoteRoot);
    final succeeded = <String>[];
    final failures = <TransferItemFailure>[];
    final pending = <DropboxPendingFile>[];
    final sessionHadWork = <String, bool>{};
    var cancelled = false;

    try {
      await _ensureBackgroundReady();
    } catch (e) {
      return BatchTransferReport(
        destinationLabel: 'Dropbox',
        totalSessions: sessionPaths.length,
        succeededSessions: const [],
        failures: [
          TransferItemFailure(sessionFolder: 'Dropbox', error: '$e'),
        ],
      );
    }

    for (final sessionPath in sessionPaths) {
      if (isCancelled != null && isCancelled()) {
        cancelled = true;
        break;
      }
      final folderName = p.basename(sessionPath);
      sessionHadWork[folderName] = false;

      List<File> files;
      try {
        final dir = Directory(sessionPath);
        if (!await dir.exists()) {
          throw StateError('Session folder missing: $sessionPath');
        }
        files = await _listSessionFiles(sessionPath);
        if (files.isEmpty) {
          throw StateError('Session folder is empty: $sessionPath');
        }
      } catch (e) {
        failures.add(
          TransferItemFailure(sessionFolder: folderName, error: '$e'),
        );
        onProgress?.call(
          TransferProgress(
            sessionFolder: folderName,
            fileName: '',
            fileIndex: 0,
            fileCount: 0,
            bytesSent: 0,
            bytesTotal: 0,
            error: '$e',
          ),
        );
        continue;
      }

      final remoteSession =
          root.isEmpty ? '/$folderName' : '/$root/$folderName';
      Map<String, int> remoteSizes = const {};
      try {
        remoteSizes = _remoteFileSizesOverride != null
            ? await _remoteFileSizesOverride(remoteSession)
            : await _remoteFileSizes(remoteSession);
      } catch (_) {
        remoteSizes = const {};
      }

      var fileIndex = 0;
      for (final file in files) {
        if (isCancelled != null && isCancelled()) {
          cancelled = true;
          break;
        }
        fileIndex++;
        final name = p.basename(file.path);
        final length = await file.length();
        if (shouldSkipIdenticalRemoteFile(
          localBytes: length,
          remoteBytes: remoteSizes[name],
        )) {
          onProgress?.call(
            TransferProgress(
              sessionFolder: folderName,
              fileName: name,
              fileIndex: fileIndex,
              fileCount: files.length,
              bytesSent: length,
              bytesTotal: length,
              skipped: true,
            ),
          );
          continue;
        }
        sessionHadWork[folderName] = true;
        pending.add(
          DropboxPendingFile(
            localPath: file.path,
            remotePath: '$remoteSession/$name',
            sessionFolder: folderName,
            fileName: name,
            length: length,
            fileIndex: fileIndex,
            fileCount: files.length,
          ),
        );
      }
      if (cancelled) break;

      // Sessions with nothing left to upload (all skipped) count as success.
      if (sessionHadWork[folderName] != true &&
          !failures.any((f) => f.sessionFolder == folderName)) {
        succeeded.add(folderName);
      }
    }

    if (cancelled) {
      return BatchTransferReport(
        destinationLabel: 'Dropbox',
        totalSessions: sessionPaths.length,
        succeededSessions: succeeded,
        failures: failures,
        cancelled: true,
      );
    }

    if (pending.isNotEmpty) {
      final uploader = _backgroundBatchUploader ??
          (_backgroundUploader ?? DropboxBackgroundUploader()).uploadAll;
      try {
        final uploadFailures = await uploader(
          files: pending,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        failures.addAll(uploadFailures);
      } on TransferCancelled {
        cancelled = true;
      }
    }

    final failedSessions = {
      for (final f in failures) f.sessionFolder,
    };
    for (final entry in sessionHadWork.entries) {
      if (entry.value &&
          !failedSessions.contains(entry.key) &&
          !succeeded.contains(entry.key)) {
        succeeded.add(entry.key);
      }
    }

    return BatchTransferReport(
      destinationLabel: 'Dropbox',
      totalSessions: sessionPaths.length,
      succeededSessions: succeeded,
      failures: failures,
      cancelled: cancelled,
    );
  }

  static Future<List<File>> _listSessionFiles(String sessionPath) async {
    final dir = Directory(sessionPath);
    final out = <File>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) out.add(entity);
    }
    out.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    return out;
  }

  static Future<void> _defaultDropboxUpload(
    String localPath,
    String remotePath,
    void Function(int bytesSent, int bytesTotal) onProgress,
  ) async {
    await Dropbox.upload(localPath, remotePath, onProgress);
  }

  /// Best-effort post-stop upload; never throws to callers.
  Future<bool> tryAutoUpload(
    String? sessionPath, {
    required bool enabled,
    String remoteRoot = defaultRemoteRoot,
  }) async {
    if (!enabled || sessionPath == null || sessionPath.isEmpty) {
      return false;
    }
    if (_ensureReadyOverride == null) {
      if (!isSupported) {
        lastError = 'Dropbox not supported on this platform';
        return false;
      }
      if (!DropboxConfig.isConfigured) {
        lastError =
            'Dropbox not configured (missing ${DropboxConfig.appKeyDefineName})';
        return false;
      }
    }
    try {
      final report = await uploadSession(sessionPath, remoteRoot: remoteRoot);
      return report.isFullSuccess;
    } catch (e) {
      lastError = '$e';
      return false;
    }
  }

  static String _normalizeRemoteRoot(String raw) {
    var s = raw.trim().replaceAll('\\', '/');
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s.isEmpty ? defaultRemoteRoot : s;
  }

  /// Basename → size for files already under [remoteSession] (App Folder path).
  static Future<Map<String, int>> _remoteFileSizes(String remoteSession) async {
    try {
      final listed = await Dropbox.listFolder(remoteSession);
      final out = <String, int>{};
      if (listed is! List) return out;
      for (final item in listed) {
        if (item is! Map) continue;
        final filesize = item['filesize'] ?? item['size'];
        if (filesize is! num) continue;
        final name = _dropboxEntryName(item);
        if (name == null || name.isEmpty) continue;
        out[name] = filesize.toInt();
      }
      return out;
    } catch (_) {
      // Folder missing or list failed — treat as empty (upload everything).
      return const {};
    }
  }

  static String? _dropboxEntryName(Map<dynamic, dynamic> item) {
    final name = item['name'];
    if (name is String && name.isNotEmpty) return name;
    final pathLower =
        item['pathLower'] ?? item['path_lower'] ?? item['pathDisplay'];
    if (pathLower is! String || pathLower.isEmpty) return null;
    final trimmed = pathLower.replaceAll('\\', '/');
    final slash = trimmed.lastIndexOf('/');
    return slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
  }
}

class _DropboxBatchAdapter implements BatchRemoteAdapter {
  _DropboxBatchAdapter({
    required this.ensureReady,
    required this.remoteRoot,
    required this.rawUpload,
    this.remoteFileSizesFn,
  });

  final Future<void> Function() ensureReady;
  final String remoteRoot;
  final DropboxRawUploadFn rawUpload;
  final Future<Map<String, int>> Function(String remoteSession)?
      remoteFileSizesFn;

  bool _ready = false;

  String _remoteSessionPath(String folderName) =>
      remoteRoot.isEmpty ? '/$folderName' : '/$remoteRoot/$folderName';

  @override
  Future<void> ensureSessionDir(String folderName) async {
    if (!_ready) {
      await ensureReady();
      _ready = true;
    }
  }

  @override
  Future<Map<String, int>> remoteFileSizes(String folderName) async {
    if (!_ready) {
      await ensureReady();
      _ready = true;
    }
    final remoteSession = _remoteSessionPath(folderName);
    if (remoteFileSizesFn != null) {
      return remoteFileSizesFn!(remoteSession);
    }
    return DropboxSync._remoteFileSizes(remoteSession);
  }

  @override
  Future<void> uploadFile({
    required File localFile,
    required String folderName,
    required String fileName,
    required int length,
    required void Function(int bytesSent, int bytesTotal) onFileProgress,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled != null && isCancelled()) {
      throw const TransferCancelled();
    }
    if (!_ready) {
      await ensureReady();
      _ready = true;
    }
    final remoteFile = '${_remoteSessionPath(folderName)}/$fileName';
    await rawUpload(localFile.path, remoteFile, (uploaded, total) {
      if (isCancelled != null && isCancelled()) {
        throw const TransferCancelled();
      }
      onFileProgress(uploaded, total);
    });
  }

  @override
  Future<void> resetConnection() async {
    _ready = false;
  }

  @override
  Future<void> close() async {}
}
