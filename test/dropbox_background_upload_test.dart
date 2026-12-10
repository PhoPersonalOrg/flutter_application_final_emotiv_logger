import 'package:flutter_emotiv_logger/sessions/dropbox_background_upload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buildTask uses Dropbox binary upload headers and path', () async {
    final uploader = DropboxBackgroundUploader(
      accessToken: () async => 'tok_test',
    );
    final task = await uploader.buildTask(
      const DropboxPendingFile(
        localPath: '/tmp/session_x/eeg.csv',
        remotePath: '/EmotivSessions/session_x/eeg.csv',
        sessionFolder: 'session_x',
        fileName: 'eeg.csv',
        length: 42,
        fileIndex: 1,
        fileCount: 2,
      ),
    );

    expect(task.url, DropboxBackgroundUploader.uploadUrl);
    expect(task.post, 'binary');
    expect(task.mimeType, 'application/octet-stream');
    expect(task.headers['Authorization'], 'Bearer tok_test');
    expect(
      task.headers['Dropbox-API-Arg'],
      contains('/EmotivSessions/session_x/eeg.csv'),
    );
    expect(task.headers['Dropbox-API-Arg'], contains('"mode":"overwrite"'));
    expect(task.group, DropboxBackgroundUploader.group);
    expect(task.filename, 'eeg.csv');
  });

  test('uploadAll rejects oversized files without enqueueing them', () async {
    final uploader = DropboxBackgroundUploader(
      accessToken: () async => 'tok_test',
    );
    final tooBig = DropboxPendingFile(
      localPath: '/tmp/session_x/huge.bin',
      remotePath: '/EmotivSessions/session_x/huge.bin',
      sessionFolder: 'session_x',
      fileName: 'huge.bin',
      length: DropboxBackgroundUploader.maxSimpleUploadBytes + 1,
      fileIndex: 1,
      fileCount: 1,
    );

    final failures = await uploader.uploadAll(files: [tooBig]);
    expect(failures, hasLength(1));
    expect(failures.single.fileName, 'huge.bin');
    expect(failures.single.error, contains('simple-upload limit'));
  });
}
