import 'dart:async';
import 'dart:convert';

import 'package:background_downloader/background_downloader.dart';
import 'package:dropbox_client/dropbox_client.dart';
import 'package:path/path.dart' as p;

import 'session_transfer.dart';

/// One local file queued for a Dropbox Content-API background upload.
class DropboxPendingFile {
  const DropboxPendingFile({
    required this.localPath,
    required this.remotePath,
    required this.sessionFolder,
    required this.fileName,
    required this.length,
    required this.fileIndex,
    required this.fileCount,
  });

  final String localPath;
  final String remotePath;
  final String sessionFolder;
  final String fileName;
  final int length;
  final int fileIndex;
  final int fileCount;
}

/// Uploads finished session files via native background URLSession (iOS) /
/// WorkManager (Android) so transfers continue when the app is locked or
/// backgrounded.
///
/// Uses Dropbox `/2/files/upload` (max 150 MiB per file) with binary bodies —
/// not [Dropbox.upload], which loads `NSData` and forces a foreground session.
class DropboxBackgroundUploader {
  DropboxBackgroundUploader({
    FileDownloader? downloader,
    Future<String> Function()? accessToken,
  })  : _downloader = downloader ?? FileDownloader(),
        _accessToken = accessToken ?? defaultAccessToken;

  final FileDownloader _downloader;
  final Future<String> Function() _accessToken;

  static const uploadUrl = 'https://content.dropboxapi.com/2/files/upload';
  static const group = 'dropbox_session_upload';
  static const maxSimpleUploadBytes = 150 * 1024 * 1024;

  /// Resolves a Dropbox OAuth access token from the linked `dropbox_client` session.
  static Future<String> defaultAccessToken() async {
    final direct = await Dropbox.getAccessToken();
    if (direct != null && direct.isNotEmpty) return direct;
    final credentials = await Dropbox.getCredentials();
    if (credentials == null || credentials.isEmpty) {
      throw StateError('Dropbox not authorized');
    }
    try {
      final json = jsonDecode(credentials);
      if (json is Map && json['access_token'] is String) {
        final token = json['access_token'] as String;
        if (token.isNotEmpty) return token;
      }
    } catch (_) {}
    throw StateError('Dropbox credentials missing access_token');
  }

  /// Builds a binary [UriUploadTask] for one local file → Dropbox App Folder path.
  Future<UriUploadTask> buildTask(DropboxPendingFile file) async {
    final token = await _accessToken();
    final arg = jsonEncode({
      'path': file.remotePath,
      'mode': 'overwrite',
      'autorename': false,
      'mute': true,
    });
    return UriUploadTask(
      fileUri: Uri.file(file.localPath),
      url: uploadUrl,
      filename: file.fileName,
      post: 'binary',
      mimeType: 'application/octet-stream',
      headers: {
        'Authorization': 'Bearer $token',
        'Dropbox-API-Arg': arg,
        // Empty value omits Content-Disposition (required for raw Dropbox body).
        'Content-Disposition': '',
      },
      updates: Updates.statusAndProgress,
      transferHints: const {
        TransferHint.binaryUpload,
        TransferHint.userInitiated,
        TransferHint.largeFile,
      },
      group: group,
      displayName: '${file.sessionFolder}/${file.fileName}',
      metaData: jsonEncode({
        'sessionFolder': file.sessionFolder,
        'fileName': file.fileName,
        'fileIndex': file.fileIndex,
        'fileCount': file.fileCount,
        'length': file.length,
      }),
      retries: 2,
    );
  }

  /// Enqueues all [files] as native background uploads and waits for completion.
  ///
  /// Progress is reported per file; cancellation cancels remaining native tasks.
  Future<List<TransferItemFailure>> uploadAll({
    required List<DropboxPendingFile> files,
    TransferProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (files.isEmpty) return const [];

    final oversized = <TransferItemFailure>[];
    final eligible = <DropboxPendingFile>[];
    for (final f in files) {
      if (f.length > maxSimpleUploadBytes) {
        oversized.add(
          TransferItemFailure(
            sessionFolder: f.sessionFolder,
            fileName: f.fileName,
            error:
                'File exceeds Dropbox simple-upload limit '
                '(${maxSimpleUploadBytes ~/ (1024 * 1024)} MiB)',
          ),
        );
        onProgress?.call(
          TransferProgress(
            sessionFolder: f.sessionFolder,
            fileName: f.fileName,
            fileIndex: f.fileIndex,
            fileCount: f.fileCount,
            bytesSent: 0,
            bytesTotal: f.length,
            error: oversized.last.error,
          ),
        );
      } else {
        eligible.add(f);
      }
    }
    if (eligible.isEmpty) return oversized;

    if (isCancelled != null && isCancelled()) {
      throw const TransferCancelled();
    }

    final tasks = <UriUploadTask>[];
    final byId = <String, DropboxPendingFile>{};
    for (final file in eligible) {
      final task = await buildTask(file);
      tasks.add(task);
      byId[task.taskId] = file;
    }

    final transfers = await _downloader.transfers.startAll(tasks);
    final failures = List<TransferItemFailure>.from(oversized);
    final pending = Map<String, Transfer>.fromEntries(
      transfers.map((t) => MapEntry(t.taskId, t)),
    );

    final progressSubs = <StreamSubscription<TaskProgressUpdate>>[];
    final statusSubs = <StreamSubscription<TaskStatusUpdate>>[];
    final done = Completer<void>();
    var cancelled = false;

    void maybeComplete() {
      if (pending.isEmpty && !done.isCompleted) {
        done.complete();
      }
    }

    void handleCancel() {
      if (cancelled) return;
      cancelled = true;
      unawaited(_downloader.cancelAll(group: group));
    }

    Timer? cancelPoll;
    if (isCancelled != null) {
      cancelPoll = Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (isCancelled()) handleCancel();
      });
    }

    for (final transfer in transfers) {
      final file = byId[transfer.taskId];
      if (file == null) continue;

      progressSubs.add(
        transfer.progressUpdates.listen((update) {
          final fraction = update.progress;
          if (fraction < 0) return;
          final sent = (fraction * file.length).round().clamp(0, file.length);
          onProgress?.call(
            TransferProgress(
              sessionFolder: file.sessionFolder,
              fileName: file.fileName,
              fileIndex: file.fileIndex,
              fileCount: file.fileCount,
              bytesSent: sent,
              bytesTotal: file.length,
            ),
          );
        }),
      );

      statusSubs.add(
        transfer.statusUpdates.listen((update) {
          if (!update.status.isFinalState) return;
          pending.remove(transfer.taskId);
          switch (update.status) {
            case TaskStatus.complete:
              onProgress?.call(
                TransferProgress(
                  sessionFolder: file.sessionFolder,
                  fileName: file.fileName,
                  fileIndex: file.fileIndex,
                  fileCount: file.fileCount,
                  bytesSent: file.length,
                  bytesTotal: file.length,
                  done: true,
                ),
              );
            case TaskStatus.canceled:
              // Batch-level cancel; no per-file failure row.
              break;
            case TaskStatus.failed:
            case TaskStatus.notFound:
              final err = update.exception?.description ??
                  update.responseBody ??
                  update.status.name;
              failures.add(
                TransferItemFailure(
                  sessionFolder: file.sessionFolder,
                  fileName: file.fileName,
                  error: err,
                ),
              );
              onProgress?.call(
                TransferProgress(
                  sessionFolder: file.sessionFolder,
                  fileName: file.fileName,
                  fileIndex: file.fileIndex,
                  fileCount: file.fileCount,
                  bytesSent: 0,
                  bytesTotal: file.length,
                  error: err,
                ),
              );
            default:
              break;
          }
          maybeComplete();
        }),
      );

      // Also await result in case status stream missed a terminal event.
      unawaited(
        transfer.result.then((update) {
          if (pending.containsKey(transfer.taskId)) {
            pending.remove(transfer.taskId);
            if (update.status == TaskStatus.failed ||
                update.status == TaskStatus.notFound) {
              final err = update.exception?.description ??
                  update.responseBody ??
                  update.status.name;
              final already = failures.any(
                (f) =>
                    f.sessionFolder == file.sessionFolder &&
                    f.fileName == file.fileName,
              );
              if (!already) {
                failures.add(
                  TransferItemFailure(
                    sessionFolder: file.sessionFolder,
                    fileName: file.fileName,
                    error: err,
                  ),
                );
              }
            }
            maybeComplete();
          }
        }),
      );
    }

    maybeComplete();
    try {
      await done.future;
    } finally {
      cancelPoll?.cancel();
      for (final s in progressSubs) {
        await s.cancel();
      }
      for (final s in statusSubs) {
        await s.cancel();
      }
    }

    if (cancelled || (isCancelled != null && isCancelled())) {
      throw const TransferCancelled();
    }
    return failures;
  }

  /// Best-effort cancel of any in-flight Dropbox background upload group.
  Future<void> cancelActive() => _downloader.cancelAll(group: group);
}

/// Parses [Transfer.metaData] JSON written by [DropboxBackgroundUploader.buildTask].
({String sessionFolder, String fileName})? parseDropboxUploadMeta(String raw) {
  try {
    final json = jsonDecode(raw);
    if (json is! Map) return null;
    final session = json['sessionFolder'];
    final name = json['fileName'];
    if (session is String && name is String) {
      return (sessionFolder: session, fileName: name);
    }
  } catch (_) {}
  return null;
}

/// Basename helper for tests / callers that only have a path string.
String dropboxUploadDisplayName(String localPath) => p.basename(localPath);
