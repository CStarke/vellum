import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/db/vellum_database.dart';
import '../../core/models/audiobook.dart';
import '../../core/utils/debug_log.dart';
import '../library/library_scanner.dart' show writeCachedCoverBytes;
import '../player/book_timeline.dart';
import 'backup_file.dart';

/// What importing a backup would do to this device's library.
class RestorePlan {
  const RestorePlan({
    required this.matches,
    required this.notFound,
    required this.unclear,
    required this.states,
    required this.bookmarks,
    required this.edits,
    required this.keptLocalProgress,
  });

  /// Backup book to the local book it belongs to.
  final List<(BackupBook, BookWithDetails)> matches;

  /// Titles with no counterpart on this device.
  final List<String> notFound;

  /// Titles that could be more than one book, so they are skipped.
  final List<String> unclear;

  final List<PlaybackStateRecord> states;
  final List<Bookmark> bookmarks;
  final List<(BackupEdits, Book)> edits;

  /// Books whose progress on this device is as new as the backup's, or newer.
  final int keptLocalProgress;

  bool get hasLibraryChanges =>
      states.isNotEmpty || bookmarks.isNotEmpty || edits.isNotEmpty;
}

class BackupExport {
  const BackupExport({
    required this.bytes,
    required this.bookCount,
    required this.skippedCovers,
  });

  final Uint8List bytes;
  final int bookCount;

  /// Custom covers left out because their image couldn't be read.
  final int skippedCovers;
}

class BackupService {
  BackupService({required this.db, required this.coverCacheDirPath});

  final VellumDatabase db;
  final String coverCacheDirPath;

  static const _coverExts = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};
  static const _maxCoverBytes = 20 * 1024 * 1024;
  static final _nonAlphaNumRe = RegExp(r'[^\p{L}\p{N}]', unicode: true);

  // --- Export ---

  Future<BackupExport> export() async {
    final covers = <String, Uint8List>{};
    var skippedCovers = 0;
    final books = <BackupBook>[];
    for (final details in await db.getAllBooksWithDetails()) {
      final book = details.book;
      // Books without any listening data have nothing to restore.
      if (details.playbackState == null &&
          details.bookmarks.isEmpty &&
          !book.hasCustomMetadata) {
        continue;
      }
      String? coverName;
      final coverPath = book.coverPath;
      if (book.hasCustomMetadata && coverPath != null) {
        coverName = await _readCover(coverPath, covers);
        if (coverName == null) skippedCovers++;
      }
      books.add(_toBackupBook(details, coverName));
    }
    final data = BackupData(
      exportedAtMs: DateTime.now().millisecondsSinceEpoch,
      settings: (await db.getSettings()).toMap(),
      books: books,
      covers: covers,
    );
    return BackupExport(
      bytes: await _encodeInBackground(data),
      bookCount: books.length,
      skippedCovers: skippedCovers,
    );
  }

  // Static so the isolate closure captures only [data].
  static Future<Uint8List> _encodeInBackground(BackupData data) =>
      Isolate.run(() => BackupCodec.encode(data));

  static Future<BackupData> decode(Uint8List bytes) =>
      Isolate.run(() => BackupCodec.decode(bytes));

  Future<String?> _readCover(
    String path,
    Map<String, Uint8List> covers,
  ) async {
    final ext = p.extension(path).toLowerCase();
    try {
      final file = File(path);
      if (!_coverExts.contains(ext) || await file.length() > _maxCoverBytes) {
        vlog('backup', 'Left out unsupported cover $path');
        return null;
      }
      final bytes = await file.readAsBytes();
      final name = '${sha1.convert(bytes)}$ext';
      covers[name] = bytes;
      return name;
    } on FileSystemException catch (e) {
      vlog('backup', 'Could not read cover $path', e);
      return null;
    }
  }

  static BackupBook _toBackupBook(BookWithDetails details, String? coverName) {
    final book = details.book;
    final timeline = BookTimeline(details.chapters);
    int chapterIndex(String chapterId, int globalMs) {
      final idx = details.chapters.indexWhere((c) => c.id == chapterId);
      if (idx >= 0) return idx;
      return details.chapters.isEmpty
          ? 0
          : timeline.fromGlobalMs(globalMs).chapterIndex;
    }

    final state = details.playbackState;
    return BackupBook(
      id: book.id,
      rawAlbum: book.rawAlbum,
      displayTitle: book.displayTitle,
      folderName: p.basename(book.folderPath),
      totalDurationMs: details.effectiveTotalDurationMs,
      chapters: [
        for (final c in details.chapters)
          BackupChapter(
            fileName: p.basename(c.filePath),
            title: c.title,
            startOffsetMs: c.startOffsetMs,
            durationMs: c.durationMs,
          ),
      ],
      progress: state == null
          ? null
          : BackupProgress(
              chapterIndex:
                  chapterIndex(state.currentChapterId, state.globalPositionMs),
              positionInChapterMs: state.positionInChapterMs,
              globalPositionMs: state.globalPositionMs,
              lastPlayedAtMs: state.lastPlayedAtMs,
              isFinished: state.isFinished,
              playbackSpeed: state.playbackSpeed,
            ),
      bookmarks: [
        for (final m in details.bookmarks)
          BackupBookmark(
            id: m.id,
            chapterIndex: chapterIndex(m.chapterId, m.globalPositionMs),
            positionInChapterMs: m.positionInChapterMs,
            globalPositionMs: m.globalPositionMs,
            note: m.note,
            createdAtMs: m.createdAtMs,
          ),
      ],
      edits: !book.hasCustomMetadata
          ? null
          : BackupEdits(
              displayTitle: book.displayTitle,
              author: book.author,
              narrator: book.narrator,
              seriesName: book.seriesName,
              seriesIndex: book.seriesIndex,
              coverName: coverName,
            ),
    );
  }

  // --- Import ---

  Future<RestorePlan> plan(BackupData data) async =>
      buildPlan(data, await db.getAllBooksWithDetails());

  /// Applies [data] in one transaction and returns what was done.
  ///
  /// The plan is rebuilt here, so anything that changed since the preview (a
  /// newer position, a new bookmark) is respected.
  Future<RestorePlan> restore(
    BackupData data, {
    required bool restoreSettings,
  }) async {
    final restorePlan = await plan(data);
    final metadata = <RestoredBookMetadata>[];
    for (final (edits, book) in restorePlan.edits) {
      final bytes = data.covers[edits.coverName];
      final ext = p.extension(edits.coverName ?? '').toLowerCase();
      metadata.add(
        RestoredBookMetadata(
          bookId: book.id,
          displayTitle: edits.displayTitle,
          author: edits.author,
          narrator: edits.narrator,
          seriesName: edits.seriesName,
          seriesIndex: edits.seriesIndex,
          coverPath: bytes != null && _coverExts.contains(ext)
              ? await writeCachedCoverBytes(
                  coverCacheDirPath,
                  book.id,
                  bytes,
                  ext,
                )
              : book.coverPath,
        ),
      );
    }
    await db.applyRestore(
      states: restorePlan.states,
      bookmarks: restorePlan.bookmarks,
      metadata: metadata,
      settings: restoreSettings
          ? mergeSettings(await db.getSettings(), data.settings)
          : null,
    );
    return restorePlan;
  }

  /// Settings missing from the backup keep their current value.
  static AppSettings mergeSettings(
    AppSettings current,
    Map<String, Object?> backup,
  ) {
    final merged = AppSettings.fromMap({...current.toMap(), ...backup});
    return merged.copyWith(
      skipBackSeconds: merged.skipBackSeconds.clamp(1, 999),
      skipForwardSeconds: merged.skipForwardSeconds.clamp(1, 999),
    );
  }

  static RestorePlan buildPlan(BackupData data, List<BookWithDetails> local) {
    final (matched, unclear) = _matchBooks(data.books, local);
    final now = DateTime.now().millisecondsSinceEpoch;
    final knownBookmarkIds = {
      for (final b in local)
        for (final m in b.bookmarks) m.id,
    };

    final matches = <(BackupBook, BookWithDetails)>[];
    final notFound = <String>[];
    final unclearTitles = <String>[];
    final states = <PlaybackStateRecord>[];
    final bookmarks = <Bookmark>[];
    final edits = <(BackupEdits, Book)>[];
    var keptLocal = 0;

    for (final source in data.books) {
      final target = matched[source];
      if (target == null) {
        (unclear.contains(source) ? unclearTitles : notFound)
            .add(source.displayTitle);
        continue;
      }
      matches.add((source, target));
      final bookId = target.book.id;

      final progress = source.progress;
      if (progress != null && target.chapters.isNotEmpty) {
        final localPlayed = target.playbackState?.lastPlayedAtMs;
        // A wrong clock on the other device must not outrank future listening.
        final backupPlayed = math.min(progress.lastPlayedAtMs, now);
        if (localPlayed == null || backupPlayed > localPlayed) {
          final at = _locate(
            source,
            target,
            progress.chapterIndex,
            progress.positionInChapterMs,
            progress.globalPositionMs,
          );
          states.add(
            PlaybackStateRecord(
              bookId: bookId,
              currentChapterId: at.chapter.id,
              positionInChapterMs: at.positionInChapterMs,
              globalPositionMs: at.globalPositionMs,
              lastPlayedAtMs: backupPlayed,
              isFinished: progress.isFinished,
              playbackSpeed: progress.playbackSpeed,
            ),
          );
        } else {
          keptLocal++;
        }
      }

      if (target.chapters.isNotEmpty) {
        for (final m in source.bookmarks) {
          if (!knownBookmarkIds.add(m.id)) continue;
          final at = _locate(
            source,
            target,
            m.chapterIndex,
            m.positionInChapterMs,
            m.globalPositionMs,
          );
          bookmarks.add(
            Bookmark(
              id: m.id,
              bookId: bookId,
              chapterId: at.chapter.id,
              positionInChapterMs: at.positionInChapterMs,
              globalPositionMs: at.globalPositionMs,
              note: m.note,
              createdAtMs: m.createdAtMs,
            ),
          );
        }
      }

      final sourceEdits = source.edits;
      if (sourceEdits != null && !target.book.hasCustomMetadata) {
        edits.add((sourceEdits, target.book));
      }
    }

    return RestorePlan(
      matches: matches,
      notFound: notFound,
      unclear: unclearTitles,
      states: states,
      bookmarks: bookmarks,
      edits: edits,
      keptLocalProgress: keptLocal,
    );
  }

  /// Same chapter layout: land in the same chapter. Otherwise (e.g. one file
  /// here, many there) use the position in the whole book.
  static TimelineTarget _locate(
    BackupBook source,
    BookWithDetails target,
    int chapterIndex,
    int positionInChapterMs,
    int globalPositionMs,
  ) {
    final timeline = BookTimeline(target.chapters);
    return source.chapters.length == target.chapters.length
        ? timeline.fromChapter(chapterIndex, positionInChapterMs)
        : timeline.fromGlobalMs(globalPositionMs);
  }

  // --- Matching ---

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(_nonAlphaNumRe, '');

  static String _filesKey(Iterable<String> fileNames) =>
      {for (final f in fileNames) f.toLowerCase()}.join('|');

  static bool _sameLength(int a, int b) =>
      a > 0 &&
      b > 0 &&
      (a - b).abs() <= math.max(5000, math.max(a, b) * 0.005);

  /// Pairs backup books with local ones, strictest evidence first. A book with
  /// several equally good candidates (or rivals for the same local book) is
  /// reported as unclear rather than guessed.
  static (Map<BackupBook, BookWithDetails>, Set<BackupBook>) _matchBooks(
    List<BackupBook> source,
    List<BookWithDetails> local,
  ) {
    final matched = <BackupBook, BookWithDetails>{};
    final unclear = <BackupBook>{};
    final available = {for (final b in local) b.book.id: b};

    final localFiles = {
      for (final b in local)
        b.book.id: _filesKey(b.chapters.map((c) => p.basename(c.filePath))),
    };
    bool sameFiles(BackupBook s, BookWithDetails l) =>
        s.chapters.isNotEmpty &&
        _filesKey(s.chapters.map((c) => c.fileName)) == localFiles[l.book.id];
    bool sameTitle(BackupBook s, BookWithDetails l) {
      final raw = _norm(s.rawAlbum);
      return raw.isNotEmpty && raw == _norm(l.book.rawAlbum);
    }

    bool lengthKnown(BackupBook s, BookWithDetails l) =>
        s.totalDurationMs > 0 && l.effectiveTotalDurationMs > 0;
    bool sameLength(BackupBook s, BookWithDetails l) =>
        _sameLength(s.totalDurationMs, l.effectiveTotalDurationMs);

    final tiers = <bool Function(BackupBook, BookWithDetails)>[
      (s, l) => s.id == l.book.id && sameFiles(s, l),
      // Names like "01.mp3" are common, so they need backing up by length, or
      // by title for files whose length isn't known yet.
      (s, l) =>
          sameFiles(s, l) &&
          (lengthKnown(s, l) ? sameLength(s, l) : sameTitle(s, l)),
      (s, l) => sameTitle(s, l) && sameLength(s, l),
    ];
    final tieBreakers = <bool Function(BackupBook, BookWithDetails)>[
      sameTitle,
      (s, l) => _norm(s.folderName) == _norm(p.basename(l.book.folderPath)),
    ];

    for (final matches in tiers) {
      final claims = <String, List<BackupBook>>{};
      for (final s in source) {
        if (matched.containsKey(s) || unclear.contains(s)) continue;
        var candidates = [
          for (final l in available.values)
            if (matches(s, l)) l,
        ];
        for (final prefer in tieBreakers) {
          if (candidates.length < 2) break;
          final narrowed = [
            for (final l in candidates)
              if (prefer(s, l)) l,
          ];
          if (narrowed.isNotEmpty) candidates = narrowed;
        }
        if (candidates.length == 1) {
          (claims[candidates.single.book.id] ??= []).add(s);
        } else if (candidates.isNotEmpty) {
          unclear.add(s);
        }
      }
      claims.forEach((localId, rivals) {
        if (rivals.length == 1) {
          matched[rivals.single] = available.remove(localId)!;
        } else {
          unclear.addAll(rivals);
        }
      });
    }
    return (matched, unclear);
  }
}
