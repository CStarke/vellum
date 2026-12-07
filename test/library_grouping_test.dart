import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/core/utils/library_grouping.dart';

BookWithDetails _makeBook({
  required String id,
  required String title,
  String? author,
  String? narrator,
  String? seriesName,
  String? seriesIndex,
}) {
  return BookWithDetails(
    book: Book(
      id: id,
      rootId: 'r1',
      rawAlbum: title,
      displayTitle: title,
      author: author,
      narrator: narrator,
      seriesName: seriesName,
      seriesIndex: seriesIndex,
      folderPath: '/tmp/$id',
      totalDurationMs: 60000,
      formatKind: AudiobookFormat.multiFile,
      contentHash: 'h-$id',
      addedAtMs: 0,
    ),
    chapters: const [],
  );
}

void main() {
  test('groupLibraryBooks groups by series with numeric index ordering', () {
    final books = [
      _makeBook(
        id: '1',
        title: 'Book Ten',
        seriesName: 'Mistborn',
        seriesIndex: '10',
      ),
      _makeBook(
        id: '2',
        title: 'Standalone Novel',
        author: 'Jane Doe',
      ),
      _makeBook(
        id: '3',
        title: 'Book Two',
        seriesName: 'mistborn',
        seriesIndex: '2',
      ),
      _makeBook(
        id: '4',
        title: 'Book One',
        seriesName: 'Mistborn',
        seriesIndex: '1',
      ),
    ];

    final sections = groupLibraryBooks(books, LibraryGroupBy.series);
    expect(sections.map((s) => s.title).toList(), ['Mistborn', 'Standalone']);
    expect(sections[0].isFallback, isFalse);
    expect(sections[1].isFallback, isTrue);
    expect(
      sections[0].books.map((b) => b.book.id).toList(),
      ['4', '3', '1'],
    );
  });

  test('groupLibraryBooks groups by author and narrator with fallbacks last', () {
    final books = [
      _makeBook(id: '1', title: 'Unknown A', narrator: 'Zed'),
      _makeBook(id: '2', title: 'Alpha Book', author: 'Alice', narrator: 'Bob'),
      _makeBook(id: '3', title: 'Beta Book', author: 'Alice'),
    ];

    final byAuthor = groupLibraryBooks(books, LibraryGroupBy.author);
    expect(byAuthor.map((s) => s.title).toList(), ['Alice', 'Unknown Author']);
    expect(byAuthor[0].books.length, 2);

    final byNarrator = groupLibraryBooks(books, LibraryGroupBy.narrator);
    expect(
      byNarrator.map((s) => s.title).toList(),
      ['Bob', 'Zed', 'Unknown Narrator'],
    );
  });

  test('VellumDatabase persists libraryGroupBy and list view mode', () async {
    final db = await VellumDatabase.openInMemory();
    addTearDown(db.close);

    final initial = await db.getSettings();
    expect(initial.libraryGroupBy, LibraryGroupBy.none);
    expect(initial.libraryGroupStyle, LibraryGroupStyle.inline);
    expect(initial.libraryViewMode, 'grid');

    await db.saveSettings(
      initial.copyWith(
        libraryViewMode: 'list',
        libraryGroupBy: LibraryGroupBy.series,
        libraryGroupStyle: LibraryGroupStyle.shelf,
      ),
    );

    final reloaded = await db.getSettings();
    expect(reloaded.libraryViewMode, 'list');
    expect(reloaded.libraryGroupBy, LibraryGroupBy.series);
    expect(reloaded.libraryGroupStyle, LibraryGroupStyle.shelf);

    await db.saveSettings(
      reloaded.copyWith(
        libraryViewMode: 'grid3',
        libraryGroupStyle: LibraryGroupStyle.stack,
      ),
    );
    final stacked = await db.getSettings();
    expect(stacked.libraryViewMode, 'grid3');
    expect(stacked.libraryGroupStyle, LibraryGroupStyle.stack);
  });

  test('VellumDatabase resets schema cleanly on version mismatch', () async {
    sqfliteFfiInit();
    final tempDir = await Directory.systemTemp.createTemp('vellum_db_reset_');
    addTearDown(() => tempDir.delete(recursive: true));
    final dbPath = '${tempDir.path}/vellum.db';

    final rawDb = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE app_settings (id INTEGER PRIMARY KEY)',
          );
        },
      ),
    );
    await rawDb.close();

    final reopened = await VellumDatabase.open(customPath: dbPath);
    addTearDown(reopened.close);

    final settings = await reopened.getSettings();
    expect(settings.libraryGroupBy, LibraryGroupBy.none);
    expect(settings.libraryGroupStyle, LibraryGroupStyle.inline);
    expect(settings.groupSingleBooks, isFalse);
  });

  test('groupLibraryBooks merges single-book groups when groupSingleBooks is true', () {
    final books = [
      _makeBook(
        id: 'p1',
        title: 'Percy 1',
        author: 'Rick Riordan',
        narrator: 'Jesse Bernstein',
        seriesName: 'Percy Jackson',
        seriesIndex: '1',
      ),
      _makeBook(
        id: 'p2',
        title: 'Percy 2',
        author: 'Rick Riordan',
        narrator: 'Jesse Bernstein',
        seriesName: 'Percy Jackson',
        seriesIndex: '2',
      ),
      _makeBook(
        id: 'sr1',
        title: 'Annihilation',
        author: 'Jeff VanderMeer',
        narrator: 'Carolyn McCormick',
        seriesName: 'Southern Reach',
        seriesIndex: '1',
      ),
      _makeBook(
        id: 'm1',
        title: 'The Martian',
        author: 'Andy Weir',
        narrator: 'R.C. Bray',
      ),
    ];

    final bySeries = groupLibraryBooks(
      books,
      LibraryGroupBy.series,
      groupSingleBooks: true,
    );
    expect(bySeries.map((s) => s.title).toList(), ['Percy Jackson', 'Single Books']);
    expect(bySeries[1].isFallback, isTrue);
    expect(
      bySeries[1].books.map((b) => b.book.displayTitle).toList(),
      ['Annihilation', 'The Martian'],
    );
    // Series metadata remains intact on the merged book.
    expect(bySeries[1].books.first.book.seriesIndex, '1');

    final byAuthor = groupLibraryBooks(
      books,
      LibraryGroupBy.author,
      groupSingleBooks: true,
    );
    expect(byAuthor.map((s) => s.title).toList(), ['Rick Riordan', 'Single Books']);
    expect(byAuthor[1].books.length, 2);

    final byNarrator = groupLibraryBooks(
      books,
      LibraryGroupBy.narrator,
      groupSingleBooks: true,
    );
    expect(byNarrator.map((s) => s.title).toList(), ['Jesse Bernstein', 'Single Books']);
    expect(byNarrator[1].books.length, 2);
  });

  test('VellumDatabase migrates v4 to v5 preserving data and persisting groupSingleBooks', () async {
    sqfliteFfiInit();
    final tempDir = await Directory.systemTemp.createTemp('vellum_db_v4_');
    addTearDown(() => tempDir.delete(recursive: true));
    final dbPath = '${tempDir.path}/vellum.db';

    final v4Db = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 4,
        onCreate: (db, version) async {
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
              has_custom_metadata INTEGER NOT NULL DEFAULT 0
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
              disc_num INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE playback_states (
              book_id TEXT PRIMARY KEY,
              current_chapter_id TEXT NOT NULL,
              position_in_chapter_ms INTEGER NOT NULL DEFAULT 0,
              global_position_ms INTEGER NOT NULL DEFAULT 0,
              last_played_at_ms INTEGER NOT NULL DEFAULT 0,
              is_finished INTEGER NOT NULL DEFAULT 0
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
              created_at_ms INTEGER NOT NULL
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
              library_group_style TEXT NOT NULL DEFAULT 'inline'
            )
          ''');
          await db.insert('library_roots', {
            'id': 'r1',
            'path': '/books',
            'label': 'Books',
            'source_type': 'local',
          });
          await db.insert('books', {
            'id': 'hp1',
            'root_id': 'r1',
            'raw_album': 'Harry Potter 1',
            'display_title': 'Philosopher Stone',
            'author': 'J.K. Rowling',
            'folder_path': '/books/hp1',
            'total_duration_ms': 60000,
            'format_kind': 'multi_file',
            'content_hash': 'h1',
            'added_at_ms': 10,
          });
          await db.insert('app_settings', {
            'id': 1,
            'skip_back_seconds': 15,
            'skip_forward_seconds': 15,
            'accent_preset': 'amber',
            'library_view_mode': 'grid',
            'clean_album_prefixes': 1,
            'library_group_by': 'series',
            'library_group_style': 'shelf',
          });
        },
      ),
    );
    await v4Db.close();

    final upgraded = await VellumDatabase.open(customPath: dbPath);
    addTearDown(upgraded.close);

    final preserved = await upgraded.getAllBooksWithDetails();
    expect(preserved.map((b) => b.book.id).toList(), ['hp1']);

    final settings = await upgraded.getSettings();
    expect(settings.libraryGroupBy, LibraryGroupBy.series);
    expect(settings.libraryGroupStyle, LibraryGroupStyle.shelf);
    expect(settings.groupSingleBooks, isFalse);

    await upgraded.saveSettings(settings.copyWith(groupSingleBooks: true));
    expect((await upgraded.getSettings()).groupSingleBooks, isTrue);
  });
}
