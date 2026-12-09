import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:macos_secure_bookmarks/macos_secure_bookmarks.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists and restores security-scoped access to a user-picked save folder
/// on sandboxed macOS (so Dropbox / custom paths survive relaunch).
class SaveDirectoryAccess {
  SaveDirectoryAccess._();

  static const bookmarkKey = 'acq.v1.saveDirectoryBookmark';
  static const _accessId = 'saveDirectory';

  /// Mint a bookmark while the file-picker grant is still active.
  static Future<void> persistPickedDirectory(String path) async {
    if (!Platform.isMacOS) return;
    try {
      final mint = await SecureBookmarks().mint(Directory(path));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(bookmarkKey, base64Encode(mint.bookmark));
    } catch (e) {
      debugPrint('SaveDirectoryAccess.persistPickedDirectory failed: $e');
    }
  }

  /// Clears the persisted bookmark (e.g. when reverting to app documents).
  static Future<void> clearBookmark() async {
    if (!Platform.isMacOS) return;
    try {
      await SecureBookmarks().release(_accessId);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(bookmarkKey);
  }

  /// Resolves the bookmark (if any), enters the security scope, and returns
  /// a usable path. Returns [path] unchanged on non-macOS. Returns `null` when
  /// the bookmark is gone/unresolvable so callers can fall back to documents.
  static Future<String?> ensureAccess(String? path) async {
    if (path == null || path.isEmpty) return null;
    if (!Platform.isMacOS) return path;

    final prefs = await SharedPreferences.getInstance();
    final encoded = prefs.getString(bookmarkKey);
    if (encoded == null || encoded.isEmpty) {
      // No bookmark — path may still work for the current process (fresh pick).
      return path;
    }

    late final Uint8List bytes;
    try {
      bytes = base64Decode(encoded);
    } catch (_) {
      await prefs.remove(bookmarkKey);
      return null;
    }

    try {
      final resolution = await SecureBookmarks().resolve(
        id: _accessId,
        bookmarkBytes: bytes,
      );
      if (resolution.stale && resolution.refreshedBookmark != null) {
        await prefs.setString(
          bookmarkKey,
          base64Encode(resolution.refreshedBookmark!),
        );
      }
      return resolution.path;
    } on UnresolvableBookmark catch (e) {
      debugPrint('SaveDirectoryAccess bookmark unresolvable: $e');
      await prefs.remove(bookmarkKey);
      return null;
    } catch (e) {
      debugPrint('SaveDirectoryAccess.ensureAccess failed: $e');
      return null;
    }
  }
}
