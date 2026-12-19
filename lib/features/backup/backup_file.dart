import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../core/models/audiobook.dart';

/// A problem with a backup that can be shown to the user as-is.
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _damaged = BackupException(
  "This file is damaged or isn't a Vellum backup. Nothing was changed.",
);

class BackupChapter {
  const BackupChapter({
    required this.fileName,
    required this.title,
    required this.startOffsetMs,
    required this.durationMs,
  });

  final String fileName;
  final String title;
  final int startOffsetMs;
  final int durationMs;
}

class BackupProgress {
  const BackupProgress({
    required this.chapterIndex,
    required this.positionInChapterMs,
    required this.globalPositionMs,
    required this.lastPlayedAtMs,
    required this.isFinished,
    required this.playbackSpeed,
  });

  final int chapterIndex;
  final int positionInChapterMs;
  final int globalPositionMs;
  final int lastPlayedAtMs;
  final bool isFinished;
  final double playbackSpeed;
}

class BackupBookmark {
  const BackupBookmark({
    required this.id,
    required this.chapterIndex,
    required this.positionInChapterMs,
    required this.globalPositionMs,
    required this.note,
    required this.createdAtMs,
  });

  final String id;
  final int chapterIndex;
  final int positionInChapterMs;
  final int globalPositionMs;
  final String note;
  final int createdAtMs;
}

/// Details the user edited by hand for one book.
class BackupEdits {
  const BackupEdits({
    required this.displayTitle,
    this.author,
    this.narrator,
    this.seriesName,
    this.seriesIndex,
    this.coverName,
  });

  final String displayTitle;
  final String? author;
  final String? narrator;
  final String? seriesName;
  final String? seriesIndex;

  /// Key into [BackupData.covers].
  final String? coverName;
}

class BackupBook {
  const BackupBook({
    required this.id,
    required this.rawAlbum,
    required this.displayTitle,
    required this.folderName,
    required this.totalDurationMs,
    required this.chapters,
    this.progress,
    this.bookmarks = const [],
    this.edits,
  });

  /// The exporting device's book ID. Derived from the folder path, so it only
  /// matches on the same device or one with identical paths.
  final String id;
  final String rawAlbum;
  final String displayTitle;
  final String folderName;
  final int totalDurationMs;
  final List<BackupChapter> chapters;
  final BackupProgress? progress;
  final List<BackupBookmark> bookmarks;
  final BackupEdits? edits;
}

class BackupData {
  const BackupData({
    required this.exportedAtMs,
    required this.settings,
    required this.books,
    this.covers = const {},
  });

  final int exportedAtMs;

  /// `AppSettings.toMap()` columns.
  final Map<String, Object?> settings;
  final List<BackupBook> books;

  /// Image bytes by name. Names are content hashes plus an extension, so a
  /// cover shared by a whole series is stored once.
  final Map<String, Uint8List> covers;
}

/// Reads and writes `.vellum` files: a zip holding `backup.json` and `covers/`.
class BackupCodec {
  BackupCodec._();

  static const int version = 1;
  static const String _format = 'vellum-backup';
  static const String _manifestName = 'backup.json';
  static const String _coverDir = 'covers/';
  static const int _maxUnpackedBytes = 1 << 30;

  static Uint8List encode(BackupData data) {
    final archive = Archive()
      ..addFile(ArchiveFile.string(_manifestName, jsonEncode(_toJson(data))));
    data.covers.forEach((name, bytes) {
      // Images are already compressed.
      archive.addFile(
        ArchiveFile.bytes('$_coverDir$name', bytes)
          ..compression = CompressionType.none,
      );
    });
    return ZipEncoder().encodeBytes(archive);
  }

  /// Throws [BackupException] for anything that isn't a complete, readable
  /// backup this version understands.
  static BackupData decode(Uint8List bytes) {
    try {
      final listing = ZipDecoder().decodeBytes(bytes);
      if (listing.files.fold<int>(0, (sum, f) => sum + f.size) >
          _maxUnpackedBytes) {
        throw _damaged;
      }
      // Second pass checks every checksum.
      final archive =
          ZipDecoder().decodeBytes(bytes, verify: true, throwOnError: true);
      final manifest = archive.findFile(_manifestName)?.readBytes();
      if (manifest == null) throw _damaged;
      final json = jsonDecode(utf8.decode(manifest)) as Map<String, dynamic>;
      if (json['format'] != _format) throw _damaged;
      if ((json['version'] as int) > version) {
        throw const BackupException(
          'This backup was made by a newer version of Vellum. '
          'Update Vellum on this device, then try again.',
        );
      }
      final covers = <String, Uint8List>{};
      for (final file in archive.files) {
        if (!file.isFile || !file.name.startsWith(_coverDir)) continue;
        final content = file.readBytes();
        if (content != null && content.isNotEmpty) {
          covers[file.name.substring(_coverDir.length)] = content;
        }
      }
      return _fromJson(json, covers);
    } on BackupException {
      rethrow;
    } catch (_) {
      // Wrong types, bad zip structure, failed checksums: all the same to the
      // user. Includes Errors, since malformed input surfaces as TypeError.
      throw _damaged;
    }
  }

  static Map<String, Object?> _toJson(BackupData data) => {
        'format': _format,
        'version': version,
        'exported_at_ms': data.exportedAtMs,
        'settings': data.settings,
        'books': [
          for (final b in data.books)
            {
              'id': b.id,
              'raw_album': b.rawAlbum,
              'display_title': b.displayTitle,
              'folder': b.folderName,
              'duration_ms': b.totalDurationMs,
              'chapters': [
                for (final c in b.chapters)
                  {
                    'file': c.fileName,
                    'title': c.title,
                    'start_ms': c.startOffsetMs,
                    'duration_ms': c.durationMs,
                  },
              ],
              if (b.progress case final s?)
                'progress': {
                  'chapter': s.chapterIndex,
                  'chapter_position_ms': s.positionInChapterMs,
                  'position_ms': s.globalPositionMs,
                  'last_played_at_ms': s.lastPlayedAtMs,
                  'finished': s.isFinished,
                  'speed': s.playbackSpeed,
                },
              'bookmarks': [
                for (final m in b.bookmarks)
                  {
                    'id': m.id,
                    'chapter': m.chapterIndex,
                    'chapter_position_ms': m.positionInChapterMs,
                    'position_ms': m.globalPositionMs,
                    'note': m.note,
                    'created_at_ms': m.createdAtMs,
                  },
              ],
              if (b.edits case final e?)
                'edits': {
                  'title': e.displayTitle,
                  'author': e.author,
                  'narrator': e.narrator,
                  'series': e.seriesName,
                  'series_index': e.seriesIndex,
                  'cover': e.coverName,
                },
            },
        ],
      };

  static int _ms(Object? value) {
    final ms = (value as num).toInt();
    return ms < 0 ? 0 : ms;
  }

  static List<Map<String, dynamic>> _maps(Object? value) =>
      (value as List).cast<Map<String, dynamic>>();

  static BackupData _fromJson(
    Map<String, dynamic> json,
    Map<String, Uint8List> covers,
  ) {
    final settings = (json['settings'] as Map).cast<String, Object?>();
    // Reject wrongly typed settings now rather than partway through a restore.
    AppSettings.fromMap(settings);
    return BackupData(
      exportedAtMs: _ms(json['exported_at_ms']),
      settings: settings,
      covers: covers,
      books: [
        for (final b in _maps(json['books']))
          BackupBook(
            id: b['id'] as String,
            rawAlbum: b['raw_album'] as String,
            displayTitle: b['display_title'] as String,
            folderName: b['folder'] as String,
            totalDurationMs: _ms(b['duration_ms']),
            chapters: [
              for (final c in _maps(b['chapters']))
                BackupChapter(
                  fileName: c['file'] as String,
                  title: c['title'] as String,
                  startOffsetMs: _ms(c['start_ms']),
                  durationMs: _ms(c['duration_ms']),
                ),
            ],
            progress: switch (b['progress'] as Map<String, dynamic>?) {
              null => null,
              final s => BackupProgress(
                  chapterIndex: _ms(s['chapter']),
                  positionInChapterMs: _ms(s['chapter_position_ms']),
                  globalPositionMs: _ms(s['position_ms']),
                  lastPlayedAtMs: _ms(s['last_played_at_ms']),
                  isFinished: s['finished'] as bool,
                  playbackSpeed:
                      normalizePlaybackSpeed((s['speed'] as num).toDouble()),
                ),
            },
            bookmarks: [
              for (final m in _maps(b['bookmarks']))
                BackupBookmark(
                  id: m['id'] as String,
                  chapterIndex: _ms(m['chapter']),
                  positionInChapterMs: _ms(m['chapter_position_ms']),
                  globalPositionMs: _ms(m['position_ms']),
                  note: m['note'] as String,
                  createdAtMs: _ms(m['created_at_ms']),
                ),
            ],
            edits: switch (b['edits'] as Map<String, dynamic>?) {
              null => null,
              final e => BackupEdits(
                  displayTitle: e['title'] as String,
                  author: e['author'] as String?,
                  narrator: e['narrator'] as String?,
                  seriesName: e['series'] as String?,
                  seriesIndex: e['series_index'] as String?,
                  coverName: e['cover'] as String?,
                ),
            },
          ),
      ],
    );
  }
}
