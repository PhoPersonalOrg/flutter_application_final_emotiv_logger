import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xdf/xdf.dart';

import '../app/save_directory_access.dart';
import '../app/save_directory_policy.dart';
import '../app/settings.dart';

const _csvFiles = ['eeg.csv', 'motion.csv', 'cq.csv', 'raw.csv'];
const _xdfFileName = 'recording.xdf';
const _metaFileName = 'session.json';

/// Result of salvaging one interrupted session folder.
class SessionRecoveryResult {
  const SessionRecoveryResult({
    required this.sessionPath,
    required this.repaired,
    this.csvLinesTruncated = 0,
    this.xdfTruncated = false,
    this.xdfFootersAppended = 0,
    this.note,
    this.error,
  });

  final String sessionPath;
  final bool repaired;
  final int csvLinesTruncated;
  final bool xdfTruncated;
  final int xdfFootersAppended;
  final String? note;
  final String? error;
}

/// Detects crash-interrupted `session_*` folders and makes CSV/XDF readable.
class SessionRecovery {
  /// Loads settings and recovers under the configured save dir + documents.
  static Future<List<SessionRecoveryResult>> recoverOnLaunch({
    String? activeSessionPath,
  }) async {
    final settings = await AppSettingsRepository().load();
    return recoverAll(
      saveDirectory: settings.saveDirectory,
      activeSessionPath: activeSessionPath,
    );
  }

  /// Scans known bases for incomplete sessions and repairs them in place.
  static Future<List<SessionRecoveryResult>> recoverAll({
    String? saveDirectory,
    String? activeSessionPath,
    String? baseDirectoryOverride,
  }) async {
    final bases = <Directory>[];
    if (baseDirectoryOverride != null && baseDirectoryOverride.isNotEmpty) {
      bases.add(Directory(baseDirectoryOverride));
    } else {
      var preferred = effectiveSaveDirectory(saveDirectory);
      if (preferred != null) {
        preferred = await SaveDirectoryAccess.ensureAccess(preferred);
      }
      if (preferred != null) {
        bases.add(Directory(preferred));
      }
      try {
        bases.add(await getApplicationDocumentsDirectory());
      } catch (_) {}
    }

    final seen = <String>{};
    final results = <SessionRecoveryResult>[];
    final active = activeSessionPath == null
        ? null
        : p.normalize(activeSessionPath);

    for (final base in bases) {
      final normalizedBase = p.normalize(base.path);
      if (!seen.add(normalizedBase)) continue;
      if (!await base.exists()) continue;

      await for (final entity in base.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith('session_')) continue;
        final sessionPath = p.normalize(entity.path);
        if (active != null && sessionPath == active) continue;

        try {
          final result = await recoverSession(sessionPath);
          if (result != null) results.add(result);
        } catch (e) {
          results.add(
            SessionRecoveryResult(
              sessionPath: sessionPath,
              repaired: false,
              error: '$e',
            ),
          );
        }
      }
    }
    return results;
  }

  /// Repairs one session folder when it looks interrupted. Returns null when
  /// the folder is already complete / not a candidate.
  static Future<SessionRecoveryResult?> recoverSession(
    String sessionPath,
  ) async {
    final metaFile = File(p.join(sessionPath, _metaFileName));
    if (!await metaFile.exists()) return null;

    Map<String, dynamic> meta;
    try {
      final raw = jsonDecode(await metaFile.readAsString());
      if (raw is! Map) return null;
      meta = Map<String, dynamic>.from(raw);
    } catch (_) {
      return null;
    }

    final status = meta['recordingStatus'] as String?;
    final xdfPath = p.join(sessionPath, _xdfFileName);
    final xdfExists = await File(xdfPath).exists();
    final needsXdf = xdfExists && xdfNeedsRepair(xdfPath);

    // Already finalized and XDF intact → nothing to do.
    if ((status == 'complete' || status == 'recovered') && !needsXdf) {
      return null;
    }

    // Candidates: crashed mid-recording, or legacy/incomplete XDF (torn/missing
    // footers). Legacy sessions without status and with complete XDF are skipped.
    final crashed = status == 'recording';
    if (!crashed && !needsXdf) return null;

    final notes = <String>[];
    final csvTruncated = await _repairCsvTails(sessionPath);
    if (csvTruncated > 0) {
      notes.add('truncated $csvTruncated partial CSV line(s)');
    }

    var xdfTruncated = false;
    var footers = 0;
    if (needsXdf) {
      final xdfResult = repairIncompleteXdf(xdfPath);
      xdfTruncated = xdfResult.truncatedTail;
      footers = xdfResult.appendedFooters;
      if (xdfTruncated) notes.add('truncated incomplete XDF tail');
      if (footers > 0) {
        notes.add('appended $footers XDF stream footer(s)');
      }
    }

    final note = notes.isEmpty
        ? 'marked recovered after interrupted recording'
        : notes.join('; ');

    meta['recordingStatus'] = 'recovered';
    meta['endedAt'] = DateTime.now().toIso8601String();
    meta['recoveryNote'] = note;
    await metaFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(meta),
    );

    return SessionRecoveryResult(
      sessionPath: sessionPath,
      repaired: true,
      csvLinesTruncated: csvTruncated,
      xdfTruncated: xdfTruncated,
      xdfFootersAppended: footers,
      note: note,
    );
  }

  /// Truncates each CSV that does not end with `\n` to the last full line.
  static Future<int> _repairCsvTails(String sessionPath) async {
    var repaired = 0;
    for (final name in _csvFiles) {
      final file = File(p.join(sessionPath, name));
      if (!await file.exists()) continue;
      if (await _truncatePartialLastLine(file)) repaired++;
    }
    return repaired;
  }

  static Future<bool> _truncatePartialLastLine(File file) async {
    final length = await file.length();
    if (length == 0) return false;

    // Prefer a byte read for the common "ends with newline" check.
    final bytes = await file.readAsBytes();
    if (bytes.isNotEmpty && bytes.last == 0x0a) return false;

    var cutAt = -1;
    for (var i = bytes.length - 1; i >= 0; i--) {
      if (bytes[i] == 0x0a) {
        cutAt = i + 1;
        break;
      }
    }
    if (cutAt < 0) return false;

    await file.writeAsBytes(bytes.sublist(0, cutAt), flush: true);
    return true;
  }
}
