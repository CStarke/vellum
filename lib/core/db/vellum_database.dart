import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/audiobook.dart';
import '../utils/debug_log.dart';

class VellumDatabase {
  VellumDatabase._(this._db);

  final Database _db;
  final StreamController<void> _rootsChanged = StreamController<void>.broadcast();
  final StreamController<Set<String>?> _booksChanged =
      StreamController<Set<String>?>.broadcast();
  final StreamController<AppSettings> _settingsChanged =
      StreamController<AppSettings>.broadcast();

  Stream<void> get rootsChanges => _rootsChanged.stream;
  Stream<Set<String>?> get bookChanges => _booksChanged.stream;
  Stream<AppSettings> get settingsChanges => _settingsChanged.stream;

  void _notifyRootsChanged() {
    if (!_rootsChanged.isClosed) _rootsChanged.add(null);
  }

  void _notifyBooksChanged([Set<String>? bookIds]) {
    if (!_booksChanged.isClosed) _booksChanged.add(bookIds);
  }

  void _notifySettingsChanged(AppSettings settings) {
    if (!_settingsChanged.isClosed) _settingsChanged.add(settings);
  }

  // app_settings.group_relay_url is no longer used (the relay is built in); the
  // column stays so existing databases need no migration.
  static const int _schemaVersion = 8;

  static OpenDatabaseOptions _buildOptions({bool enableWal = false}) =>
      OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          await db.execute('PRAGMA busy_timeout = 5000');
          if (enableWal) {
            try {
              await db.rawQuery('PRAGMA journal_mode = WAL');
            } catch (e) {
              vlog('db', 'Could not enable WAL mode', e);
            }
          }
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onDowngrade: _resetSchema,
      );

  static Future<VellumDatabase> open({String? customPath}) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dbPath = customPath ??
        p.join(
          (await getApplicationSupportDirectory()).path,
          'vellum.db',
        );

    final db = await databaseFactory.openDatabase(
      dbPath,
      options: _buildOptions(enableWal: true),
    );
    return VellumDatabase._(db);
  }

  static Future<VellumDatabase> openInMemory() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: _buildOptions(enableWal: false),
    );
    return VellumDatabase._(db);
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 4) {
      await _resetSchema(db, oldVersion, newVersion);
      return;
    }
    if (oldVersion < 5) {
      final cols = await db.rawQuery('PRAGMA table_info(app_settings)');
      final hasCol = cols.any((c) => c['name'] == 'group_single_books');
      if (!hasCol) {
        await db.execute(
          'ALTER TABLE app_settings ADD COLUMN group_single_books INTEGER NOT NULL DEFAULT 0',
        );
      }
    }
    if (oldVersion < 6) {
      await _createIndexes(db);
    }
    if (oldVersion < 7) {
      final cols = await db.rawQuery('PRAGMA table_info(playback_states)');
      final hasCol = cols.any((c) => c['name'] == 'playback_speed');
      if (!hasCol) {
        await db.execute(
          'ALTER TABLE playback_states ADD COLUMN playback_speed REAL NOT NULL DEFAULT 1.0',
        );
      }
    }
    if (oldVersion < 8) {
      final cols = await db.rawQuery('PRAGMA table_info(app_settings)');
      final colNames = cols.map((c) => c['name'] as String?).toSet();
      if (!colNames.contains('listener_name')) {
        await db.execute(
          "ALTER TABLE app_settings ADD COLUMN listener_name TEXT NOT NULL DEFAULT 'Listener'",
        );
      }
      if (!colNames.contains('group_relay_url')) {
        await db.execute(
          'ALTER TABLE app_settings ADD COLUMN group_relay_url TEXT',
        );
      }
    }
  }

  static Future<void> _resetSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    for (final table in const [
      'bookmarks',
      'playback_states',
      'chapters',
      'books',
      'library_roots',
      'app_settings',
    ]) {
      await db.execute('DROP TABLE IF EXISTS $table');
    }
    await _onCreate(db, newVersion);
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE library_roots (
        id TEXT PRIMARY KEY,
        path TEXT NOT NULL UNIQUE,
        label TEXT NOT NULL,
        source_type TEXT NOT NULL DEFAULT 'local',
        last_scanned_at_ms INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE books (
        id TEXT PRIMARY KEY,
        root_id TEXT NOT NULL,
        raw_album TEXT NOT NULL,
        display_title TEXT NOT NULL,
        author TEXT,
        narrator TEXT,
        series_name TEXT,
        series_index TEXT,
        folder_path TEXT NOT NULL,
        cover_path TEXT,
        total_duration_ms INTEGER NOT NULL DEFAULT 0,
        format_kind TEXT NOT NULL,
        content_hash TEXT NOT NULL,
        added_at_ms INTEGER NOT NULL,
        has_custom_metadata INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (root_id) REFERENCES library_roots(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE chapters (
        id TEXT PRIMARY KEY,
        book_id TEXT NOT NULL,
        index_num INTEGER NOT NULL,
        title TEXT NOT NULL,
        file_path TEXT NOT NULL,
        start_offset_ms INTEGER NOT NULL DEFAULT 0,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        track_num INTEGER,
        disc_num INTEGER,
        FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE playback_states (
        book_id TEXT PRIMARY KEY,
        current_chapter_id TEXT NOT NULL,
        position_in_chapter_ms INTEGER NOT NULL DEFAULT 0,
        global_position_ms INTEGER NOT NULL DEFAULT 0,
        last_played_at_ms INTEGER NOT NULL DEFAULT 0,
        is_finished INTEGER NOT NULL DEFAULT 0,
        playback_speed REAL NOT NULL DEFAULT 1.0,
        FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE bookmarks (
        id TEXT PRIMARY KEY,
        book_id TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        position_in_chapter_ms INTEGER NOT NULL DEFAULT 0,
        global_position_ms INTEGER NOT NULL DEFAULT 0,
        note TEXT NOT NULL DEFAULT '',
        created_at_ms INTEGER NOT NULL,
        FOREIGN KEY (book_id) REFERENCES books(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        skip_back_seconds INTEGER NOT NULL DEFAULT 15,
        skip_forward_seconds INTEGER NOT NULL DEFAULT 15,
        accent_preset TEXT NOT NULL DEFAULT 'amber',
        library_view_mode TEXT NOT NULL DEFAULT 'grid',
        clean_album_prefixes INTEGER NOT NULL DEFAULT 1,
        library_group_by TEXT NOT NULL DEFAULT 'none',
        library_group_style TEXT NOT NULL DEFAULT 'inline',
        group_single_books INTEGER NOT NULL DEFAULT 0,
        listener_name TEXT NOT NULL DEFAULT 'Listener',
        group_relay_url TEXT
      )
    ''');

    await db.insert('app_settings', const AppSettings().toMap());
    await _createIndexes(db);
  }

  static Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_books_root_id ON books(root_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_chapters_book_index ON chapters(book_id, index_num)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bookmarks_book_created ON bookmarks(book_id, created_at_ms)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playback_states_last_played ON playback_states(last_played_at_ms)',
    );
  }

  Future<void> close() async {
    await _rootsChanged.close();
    await _booksChanged.close();
    await _settingsChanged.close();
    await _db.close();
  }

  // --- Library Roots ---

  Future<List<LibraryRoot>> getLibraryRoots() async {
    final rows = await _db.query('library_roots', orderBy: 'label ASC');
    return rows.map(LibraryRoot.fromMap).toList();
  }

  Future<void> upsertLibraryRoot(LibraryRoot root) async {
    await _db.transaction((txn) async {
      // Update in place rather than INSERT OR REPLACE so ON DELETE CASCADE
      // never wipes books/progress for this root.
      final existingByPath = await txn.query(
        'library_roots',
        columns: ['id'],
        where: 'path = ?',
        whereArgs: [root.path],
        limit: 1,
      );
      final targetId = existingByPath.isNotEmpty
          ? existingByPath.first['id']! as String
          : root.id;
      final updated = await txn.update(
        'library_roots',
        {
          'path': root.path,
          'label': root.label,
          'source_type': root.sourceType,
          if (root.lastScannedAtMs != null)
            'last_scanned_at_ms': root.lastScannedAtMs,
        },
        where: 'id = ?',
        whereArgs: [targetId],
      );
      if (updated == 0) {
        await txn.insert('library_roots', root.toMap());
      }
    });
    _notifyRootsChanged();
  }

  Future<void> updateLibraryRootScanned(String rootId, int timestampMs) async {
    await _db.update(
      'library_roots',
      {'last_scanned_at_ms': timestampMs},
      where: 'id = ?',
      whereArgs: [rootId],
    );
    _notifyRootsChanged();
  }

  Future<void> deleteLibraryRoot(String rootId) async {
    await _db.delete(
      'library_roots',
      where: 'id = ?',
      whereArgs: [rootId],
    );
    _notifyRootsChanged();
    _notifyBooksChanged();
  }

  // --- Books & Chapters ---

  Future<Map<String, ({String contentHash, String? coverPath})>>
      getBookScanIndexForRoot(String rootId) async {
    final rows = await _db.query(
      'books',
      columns: ['id', 'content_hash', 'cover_path'],
      where: 'root_id = ?',
      whereArgs: [rootId],
    );
    return {
      for (final row in rows)
        row['id']! as String: (
          contentHash: (row['content_hash'] as String?) ?? '',
          coverPath: row['cover_path'] as String?,
        ),
    };
  }

  /// The audio files of each book stored for [folderPath].
  Future<List<({String bookId, String title, Set<String> files})>>
      getBookFilesInFolder(String rootId, String folderPath) async {
    final rows = await _db.rawQuery(
      'SELECT DISTINCT b.id, b.display_title, c.file_path '
      'FROM books b JOIN chapters c ON c.book_id = b.id '
      'WHERE b.root_id = ? AND b.folder_path = ?',
      [rootId, folderPath],
    );
    final titles = <String, String>{};
    final files = <String, Set<String>>{};
    for (final row in rows) {
      final id = row['id']! as String;
      titles[id] = row['display_title']! as String;
      (files[id] ??= {}).add(row['file_path']! as String);
    }
    return [
      for (final MapEntry(:key, :value) in files.entries)
        (bookId: key, title: titles[key]!, files: value),
    ];
  }

  /// Upserts a scanned book and replaces its chapter index while preserving
  /// playback progress, bookmarks, and any user metadata overrides.
  Future<void> upsertScannedBook(Book book, List<Chapter> chapters) async {
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'books',
        columns: [
          'display_title',
          'author',
          'narrator',
          'series_name',
          'series_index',
          'cover_path',
          'added_at_ms',
          'has_custom_metadata',
        ],
        where: 'id = ?',
        whereArgs: [book.id],
        limit: 1,
      );

      var bookToSave = book;
      if (existing.isNotEmpty) {
        final row = existing.first;
        final existingAddedAt = (row['added_at_ms'] as int?) ?? book.addedAtMs;
        final hasCustom = ((row['has_custom_metadata'] as int?) ?? 0) == 1;
        bookToSave = Book(
          id: book.id,
          rootId: book.rootId,
          rawAlbum: book.rawAlbum,
          displayTitle: hasCustom
              ? ((row['display_title'] as String?) ?? book.displayTitle)
              : book.displayTitle,
          author: hasCustom ? (row['author'] as String?) : book.author,
          narrator: hasCustom ? (row['narrator'] as String?) : book.narrator,
          seriesName:
              hasCustom ? (row['series_name'] as String?) : book.seriesName,
          seriesIndex:
              hasCustom ? (row['series_index'] as String?) : book.seriesIndex,
          folderPath: book.folderPath,
          coverPath: hasCustom ? (row['cover_path'] as String?) : book.coverPath,
          totalDurationMs: book.totalDurationMs,
          formatKind: book.formatKind,
          contentHash: book.contentHash,
          addedAtMs: existingAddedAt,
          hasCustomMetadata: hasCustom,
        );
        // Update in place instead of INSERT OR REPLACE so playback_states and
        // bookmarks are never deleted by ON DELETE CASCADE.
        final updateMap = bookToSave.toMap()..remove('id');
        await txn.update(
          'books',
          updateMap,
          where: 'id = ?',
          whereArgs: [book.id],
        );
      } else {
        await txn.insert('books', bookToSave.toMap());
      }

      final batch = txn.batch();
      batch.delete('chapters', where: 'book_id = ?', whereArgs: [book.id]);
      for (final chapter in chapters) {
        batch.insert('chapters', chapter.toMap());
      }
      await batch.commit(noResult: true);
    });
    _notifyBooksChanged({book.id});
  }

  Future<void> updateBookMetadata({
    required String bookId,
    required String displayTitle,
    required String? author,
    required String? narrator,
    required String? seriesName,
    required String? seriesIndex,
    required String? coverPath,
    required bool hasCustomMetadata,
  }) async {
    await _db.update(
      'books',
      {
        'display_title': displayTitle,
        'author': author,
        'narrator': narrator,
        'series_name': seriesName,
        'series_index': seriesIndex,
        'cover_path': coverPath,
        'has_custom_metadata': hasCustomMetadata ? 1 : 0,
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
    _notifyBooksChanged({bookId});
  }

  /// Applies selective metadata overrides across [bookIds] in one transaction.
  Future<void> updateBooksMetadataBatch({
    required List<String> bookIds,
    required BookMetadataBatchPatch patch,
  }) async {
    if (bookIds.isEmpty) return;
    await _db.transaction((txn) async {
      for (final id in bookIds) {
        final values = <String, Object?>{
          'has_custom_metadata': 1,
          if (patch.updateAuthor) 'author': patch.author,
          if (patch.updateNarrator) 'narrator': patch.narrator,
          if (patch.updateSeriesName) 'series_name': patch.seriesName,
          if (patch.updateCover) 'cover_path': patch.coverPathsByBookId[id],
          if (patch.seriesIndicesByBookId != null &&
              patch.seriesIndicesByBookId!.containsKey(id))
            'series_index': patch.seriesIndicesByBookId![id],
        };
        await txn.update(
          'books',
          values,
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
    _notifyBooksChanged(bookIds.toSet());
  }

  /// Clears custom metadata flags across [bookIds] without disturbing content hashes.
  Future<void> resetBooksMetadataFlags(List<String> bookIds) async {
    if (bookIds.isEmpty) return;
    await _db.transaction((txn) async {
      for (final id in bookIds) {
        await txn.update(
          'books',
          {'has_custom_metadata': 0},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
    _notifyBooksChanged(bookIds.toSet());
  }

  Future<int> countBooksForRoot(String rootId) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM books WHERE root_id = ?',
      [rootId],
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// Deletes books of [rootId] that a scan did not find. Books whose folder is
  /// inside one of [protectedDirs] (folders the scan failed to list) are kept,
  /// since deletion cascades to their progress and bookmarks.
  Future<void> deleteMissingBooksForRoot(
    String rootId,
    Set<String> presentBookIds, {
    Set<String> protectedDirs = const {},
  }) async {
    final deletedIds = <String>{};
    bool isProtected(String folder) => protectedDirs.any(
          (dir) => p.equals(dir, folder) || p.isWithin(dir, folder),
        );
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'books',
        columns: ['id', 'folder_path'],
        where: 'root_id = ?',
        whereArgs: [rootId],
      );
      final batch = txn.batch();
      for (final row in rows) {
        final id = row['id']! as String;
        final folder = row['folder_path'] as String? ?? '';
        if (!presentBookIds.contains(id) && !isProtected(folder)) {
          deletedIds.add(id);
          batch.delete('books', where: 'id = ?', whereArgs: [id]);
        }
      }
      if (deletedIds.isNotEmpty) {
        await batch.commit(noResult: true);
      }
    });
    if (deletedIds.isNotEmpty) {
      _notifyBooksChanged(deletedIds);
    }
  }

  Future<Set<String>> getAllBookCoverPaths() async {
    final rows = await _db.query(
      'books',
      columns: ['cover_path'],
      where: 'cover_path IS NOT NULL',
    );
    return {
      for (final row in rows)
        if (row['cover_path'] is String) row['cover_path']! as String,
    };
  }

  Future<String?> getSampleChapterPathForRoot(String rootId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.file_path
      FROM chapters c
      INNER JOIN books b ON b.id = c.book_id
      WHERE b.root_id = ?
      LIMIT 1
      ''',
      [rootId],
    );
    if (rows.isEmpty) return null;
    return rows.first['file_path'] as String?;
  }

  Future<void> updateChapterDuration(
    String bookId,
    String chapterId,
    int durationMs,
  ) async {
    await _db.transaction((txn) async {
      await txn.update(
        'chapters',
        {'duration_ms': durationMs},
        where: 'id = ?',
        whereArgs: [chapterId],
      );
      final chapterRows = await txn.query(
        'chapters',
        columns: ['duration_ms'],
        where: 'book_id = ?',
        whereArgs: [bookId],
      );
      final total = chapterRows.fold<int>(
        0,
        (sum, r) => sum + ((r['duration_ms'] as int?) ?? 0),
      );
      await txn.update(
        'books',
        {'total_duration_ms': total},
        where: 'id = ?',
        whereArgs: [bookId],
      );
    });
    _notifyBooksChanged({bookId});
  }

  Future<List<BookWithDetails>> getAllBooksWithDetails() async {
    final (bookRows, chapterRows, stateRows, bookmarkRows) =
        await _db.transaction((txn) async {
      final b = await txn.query('books');
      if (b.isEmpty) {
        return (
          const <Map<String, Object?>>[],
          const <Map<String, Object?>>[],
          const <Map<String, Object?>>[],
          const <Map<String, Object?>>[],
        );
      }
      final c = await txn.query('chapters', orderBy: 'book_id ASC, index_num ASC');
      final s = await txn.query('playback_states');
      final bm = await txn.query('bookmarks', orderBy: 'created_at_ms DESC');
      return (b, c, s, bm);
    });
    if (bookRows.isEmpty) return [];

    final chaptersByBook = <String, List<Chapter>>{};
    for (final row in chapterRows) {
      final ch = Chapter.fromMap(row);
      (chaptersByBook[ch.bookId] ??= []).add(ch);
    }

    final stateByBook = <String, PlaybackStateRecord>{};
    for (final row in stateRows) {
      final state = PlaybackStateRecord.fromMap(row);
      stateByBook[state.bookId] = state;
    }

    final bookmarksByBook = <String, List<Bookmark>>{};
    for (final row in bookmarkRows) {
      final bm = Bookmark.fromMap(row);
      (bookmarksByBook[bm.bookId] ??= []).add(bm);
    }

    final result = bookRows.map((row) {
      final book = Book.fromMap(row);
      return BookWithDetails(
        book: book,
        chapters: chaptersByBook[book.id] ?? const [],
        playbackState: stateByBook[book.id],
        bookmarks: bookmarksByBook[book.id] ?? const [],
      );
    }).toList();

    result.sort((a, b) {
      final at = a.playbackState?.lastPlayedAtMs ?? 0;
      final bt = b.playbackState?.lastPlayedAtMs ?? 0;
      if (at != bt) return bt.compareTo(at);
      return a.book.displayTitle
          .toLowerCase()
          .compareTo(b.book.displayTitle.toLowerCase());
    });
    return result;
  }

  Future<BookWithDetails?> getBookWithDetails(String bookId) async {
    final rows = await _db.query(
      'books',
      where: 'id = ?',
      whereArgs: [bookId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final book = Book.fromMap(rows.first);
    final chapterRows = await _db.query(
      'chapters',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'index_num ASC',
    );
    final stateRows = await _db.query(
      'playback_states',
      where: 'book_id = ?',
      whereArgs: [bookId],
      limit: 1,
    );
    final bookmarkRows = await _db.query(
      'bookmarks',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'created_at_ms DESC',
    );

    return BookWithDetails(
      book: book,
      chapters: chapterRows.map(Chapter.fromMap).toList(),
      playbackState:
          stateRows.isEmpty ? null : PlaybackStateRecord.fromMap(stateRows.first),
      bookmarks: bookmarkRows.map(Bookmark.fromMap).toList(),
    );
  }

  // --- Playback State ---

  Future<BookWithDetails?> getMostRecentlyPlayedBook() async {
    final rows = await _db.query(
      'playback_states',
      columns: ['book_id'],
      orderBy: 'last_played_at_ms DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final bookId = rows.first['book_id'] as String?;
    if (bookId == null) return null;
    return getBookWithDetails(bookId);
  }

  Future<void> savePlaybackState(PlaybackStateRecord state) async {
    await _db.insert(
      'playback_states',
      state.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notifyBooksChanged({state.bookId});
  }

  // --- Bookmarks ---

  Future<void> insertBookmark(Bookmark bookmark) async {
    await _db.insert(
      'bookmarks',
      bookmark.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notifyBooksChanged({bookmark.bookId});
  }

  Future<void> updateBookmarkNote(String bookmarkId, String note) async {
    final bookId = await _db.transaction((txn) async {
      final rows = await txn.query(
        'bookmarks',
        columns: ['book_id'],
        where: 'id = ?',
        whereArgs: [bookmarkId],
        limit: 1,
      );
      await txn.update(
        'bookmarks',
        {'note': note},
        where: 'id = ?',
        whereArgs: [bookmarkId],
      );
      return rows.isEmpty ? null : rows.first['book_id'] as String?;
    });
    _notifyBooksChanged(bookId != null ? {bookId} : null);
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    final bookId = await _db.transaction((txn) async {
      final rows = await txn.query(
        'bookmarks',
        columns: ['book_id'],
        where: 'id = ?',
        whereArgs: [bookmarkId],
        limit: 1,
      );
      await txn.delete(
        'bookmarks',
        where: 'id = ?',
        whereArgs: [bookmarkId],
      );
      return rows.isEmpty ? null : rows.first['book_id'] as String?;
    });
    _notifyBooksChanged(bookId != null ? {bookId} : null);
  }

  // --- Backup restore ---

  /// Applies an imported backup in one transaction, so a failure partway leaves
  /// the library exactly as it was. Never deletes anything.
  Future<void> applyRestore({
    required List<PlaybackStateRecord> states,
    required List<Bookmark> bookmarks,
    required List<RestoredBookMetadata> metadata,
    AppSettings? settings,
  }) async {
    await _db.transaction((txn) async {
      for (final m in metadata) {
        await txn.update(
          'books',
          {
            'display_title': m.displayTitle,
            'author': m.author,
            'narrator': m.narrator,
            'series_name': m.seriesName,
            'series_index': m.seriesIndex,
            'cover_path': m.coverPath,
            'has_custom_metadata': 1,
          },
          where: 'id = ?',
          whereArgs: [m.bookId],
        );
      }
      for (final state in states) {
        await txn.insert(
          'playback_states',
          state.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final bookmark in bookmarks) {
        await txn.insert('bookmarks', bookmark.toMap());
      }
      if (settings != null) {
        await txn.insert(
          'app_settings',
          settings.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    _notifyBooksChanged();
    if (settings != null) _notifySettingsChanged(settings);
  }

  // --- Settings ---

  Future<AppSettings> getSettings() async {
    final rows = await _db.query(
      'app_settings',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return const AppSettings();
    return AppSettings.fromMap(rows.first);
  }

  Future<void> saveSettings(AppSettings settings) async {
    await _db.insert(
      'app_settings',
      settings.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notifySettingsChanged(settings);
  }
}
