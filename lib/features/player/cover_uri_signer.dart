import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/utils/debug_log.dart';

/// Signs cover image paths published through Android's `CoverArtProvider`.
///
/// The provider is exported (Android Auto and System UI must read artwork from
/// another process), so it must not serve arbitrary paths: any other app could
/// then read every image Vellum can read, including the photo library. Instead,
/// Vellum signs each path it publishes with a per-install secret and the
/// provider only serves paths whose signature verifies.
///
/// The key is a random 32-byte file, [keyFileName], in the app support
/// directory (`Context.getFilesDir()` on Android), which `CoverArtProvider.kt`
/// reads. It never leaves the device.
class CoverUriSigner {
  CoverUriSigner._();

  static const String keyFileName = 'cover_uri_key';
  static const int _keyLength = 32;

  static List<int>? _key;

  /// Loads the key from [supportDirPath], creating it on first run.
  static Future<void> init(String supportDirPath) async {
    final file = File(p.join(supportDirPath, keyFileName));
    try {
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.length == _keyLength) {
          _key = bytes;
          return;
        }
      }
      final rng = math.Random.secure();
      final bytes = List<int>.generate(_keyLength, (_) => rng.nextInt(256));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      _key = bytes;
    } catch (e) {
      vlog('app', 'Could not load the cover signing key', e);
      // Without a key, covers are simply not published to other processes.
      _key = null;
    }
  }

  /// Hex HMAC-SHA256 of [path], or null when no key is loaded.
  static String? sign(String path) {
    final key = _key;
    if (key == null) return null;
    return Hmac(sha256, key).convert(utf8.encode(path)).toString();
  }

  @visibleForTesting
  static void setKeyForTesting(List<int>? key) => _key = key;
}
