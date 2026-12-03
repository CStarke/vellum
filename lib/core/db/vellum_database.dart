import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/audiobook.dart';

class VellumDatabase {
  VellumDatabase._(this._db);

  final Database _db;

  static const int _schemaVersion = 2;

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
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return VellumDatabase._(db);
  }

  static Future<VellumDatabase> openInMemory() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return VellumDatabase._(db);
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute(
        'ALTER TABLE books ADD COLUMN has_custom_metadata INTEGER NOT NULL DEFAULT 0',
      );
    }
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
        clean_album_prefixes INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.insert('app_settings', const AppSettings().toMap());
  }

  Future<void> close() => _db.close();

  // --- Library Roots ---

  Future<List<LibraryRoot>> getLibraryRoots() async {
    final rows = await _db.query('library_roots', orderBy: 'label ASC');
    return rows.map(LibraryRoot.fromMap).toList();
  }

  Future<void> upsertLibraryRoot(LibraryRoot root) async {
    await _db.insert(
      'library_roots',
      root.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateLibraryRootScanned(String rootId, int timestampMs) async {
    await _db.update(
      'library_roots',
      {'last_scanned_at_ms': timestampMs},
      where: 'id = ?',
      whereArgs: [rootId],
    );
  }

  Future<void> deleteLibraryRoot(String rootId) async {
    await _db.delete(
      'library_roots',
      where: 'id = ?',
      whereArgs: [rootId],
    );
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
          'has_custom_metadata',
        ],
        where: 'id = ?',
        whereArgs: [book.id],
        limit: 1,
      );

      var bookToSave = book;
      if (existing.isNotEmpty &&
          ((existing.first['has_custom_metadata'] as int?) ?? 0) == 1) {
        final row = existing.first;
        bookToSave = Book(
          id: book.id,
          rootId: book.rootId,
          rawAlbum: book.rawAlbum,
          displayTitle: (row['display_title'] as String?) ?? book.displayTitle,
          author: row['author'] as String?,
          narrator: row['narrator'] as String?,
          seriesName: row['series_name'] as String?,
          seriesIndex: row['series_index'] as String?,
          folderPath: book.folderPath,
          coverPath: row['cover_path'] as String?,
          totalDurationMs: book.totalDurationMs,
          formatKind: book.formatKind,
          contentHash: book.contentHash,
          addedAtMs: book.addedAtMs,
          hasCustomMetadata: true,
        );
      }

      await txn.insert(
        'books',
        bookToSave.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete('chapters', where: 'book_id = ?', whereArgs: [book.id]);
      for (final chapter in chapters) {
        await txn.insert(
          'chapters',
          chapter.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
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
    bool resetContentHash = false,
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
        if (resetContentHash) 'content_hash': '',
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<void> deleteMissingBooksForRoot(
    String rootId,
    Set<String> presentBookIds,
  ) async {
    final rows = await _db.query(
      'books',
      columns: ['id'],
      where: 'root_id = ?',
      whereArgs: [rootId],
    );
    for (final row in rows) {
      final id = row['id']! as String;
      if (!presentBookIds.contains(id)) {
        await _db.delete('books', where: 'id = ?', whereArgs: [id]);
      }
    }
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
  }

  Future<List<BookWithDetails>> getAllBooksWithDetails() async {
    final bookRows = await _db.query(
      'books',
      orderBy: 'display_title COLLATE NOCASE ASC',
    );
    if (bookRows.isEmpty) return [];

    final chapterRows = await _db.query(
      'chapters',
      orderBy: 'book_id ASC, index_num ASC',
    );
    final stateRows = await _db.query('playback_states');
    final bookmarkRows = await _db.query(
      'bookmarks',
      orderBy: 'created_at_ms DESC',
    );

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
  }

  // --- Bookmarks ---

  Future<void> insertBookmark(Bookmark bookmark) async {
    await _db.insert(
      'bookmarks',
      bookmark.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateBookmarkNote(String bookmarkId, String note) async {
    await _db.update(
      'bookmarks',
      {'note': note},
      where: 'id = ?',
      whereArgs: [bookmarkId],
    );
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    await _db.delete(
      'bookmarks',
      where: 'id = ?',
      whereArgs: [bookmarkId],
    );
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
  }
}
