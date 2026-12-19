import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/library/library_scanner.dart';
import 'package:vellum/features/library/metadata_parser.dart';

Uint8List _be32(int v) => Uint8List.fromList([
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);

Uint8List _sync32(int v) => Uint8List.fromList([
      (v >> 21) & 0x7F,
      (v >> 14) & 0x7F,
      (v >> 7) & 0x7F,
      v & 0x7F,
    ]);

Uint8List _id3TextFrame(String id, String text) {
  final payload = [0x03, ...utf8.encode(text)]; // UTF-8
  return Uint8List.fromList([
    ...latin1.encode(id),
    ..._be32(payload.length),
    0x00,
    0x00,
    ...payload,
  ]);
}

Uint8List _id3TxxxFrame(String desc, String value) {
  final payload = [0x03, ...utf8.encode(desc), 0x00, ...utf8.encode(value)];
  return Uint8List.fromList([
    ...latin1.encode('TXXX'),
    ..._be32(payload.length),
    0x00,
    0x00,
    ...payload,
  ]);
}

Uint8List _id3ApicFrame(List<int> imageBytes) {
  final payload = [
    0x00, // ISO-8859-1
    ...latin1.encode('image/jpeg'),
    0x00,
    0x03, // front cover
    0x00, // empty description
    ...imageBytes,
  ];
  return Uint8List.fromList([
    ...latin1.encode('APIC'),
    ..._be32(payload.length),
    0x00,
    0x00,
    ...payload,
  ]);
}

Uint8List _id3ChapFrame(
  String elementId,
  int startMs,
  int endMs,
  String title,
) {
  final sub = _id3TextFrame('TIT2', title);
  final payload = [
    ...latin1.encode(elementId),
    0x00,
    ..._be32(startMs),
    ..._be32(endMs),
    ..._be32(0xFFFFFFFF),
    ..._be32(0xFFFFFFFF),
    ...sub,
  ];
  return Uint8List.fromList([
    ...latin1.encode('CHAP'),
    ..._be32(payload.length),
    0x00,
    0x00,
    ...payload,
  ]);
}

Uint8List _buildId3v23File(List<Uint8List> frames) {
  final body = frames.expand((f) => f).toList();
  return Uint8List.fromList([
    0x49, 0x44, 0x33, // ID3
    0x03, 0x00, // v2.3
    0x00,
    ..._sync32(body.length),
    ...body,
  ]);
}

void main() {
  group('CueParser', () {
    test('parses CUE tracks into timed chapters', () {
      const cue = '''
PERFORMER "Frank Herbert"
TITLE "Dune"
FILE "Dune.mp3" MP3
  TRACK 01 AUDIO
    TITLE "Book I: Dune"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Chapter 2"
    INDEX 01 10:30:00
''';
      final parsed = CueParser.parseString(cue, totalAudioDurationMs: 1200000);
      expect(parsed.albumTitle, 'Dune');
      expect(parsed.performer, 'Frank Herbert');
      expect(parsed.targetAudioFileName, 'Dune.mp3');
      expect(parsed.chapters.length, 2);
      expect(parsed.chapters[0].startOffsetMs, 0);
      expect(parsed.chapters[0].durationMs, 630000);
      expect(parsed.chapters[1].startOffsetMs, 630000);
      expect(parsed.chapters[1].durationMs, 570000);
    });
  });

  group('ID3 parser & LibraryScanner', () {
    late Directory tempDir;
    late VellumDatabase db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('vellum_test_');
      db = await VellumDatabase.openInMemory();
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('parses multi-file chapters, HP01 album, and sidecar jpg', () async {
      final bookDir = Directory(p.join(tempDir.path, 'HP01'));
      await bookDir.create(recursive: true);

      final ch2Bytes = _buildId3v23File([
        _id3TextFrame('TIT2', 'Chapter 02 - The Vanishing Glass'),
        _id3TextFrame('TALB', "HP01: Harry Potter And The Philosopher's Stone"),
        _id3TextFrame('TPE1', 'Jim Dale'),
        _id3TextFrame('TRCK', '2/17'),
        _id3TextFrame('TLEN', '120000'),
      ]);
      final ch1Bytes = _buildId3v23File([
        _id3TextFrame('TIT2', 'Chapter 01 - The Boy Who Lived'),
        _id3TextFrame('TALB', "HP01: Harry Potter And The Philosopher's Stone"),
        _id3TextFrame('TPE1', 'Jim Dale'),
        _id3TextFrame('TRCK', '1/17'),
        _id3TextFrame('TLEN', '90000'),
      ]);

      await File(p.join(bookDir.path, 'Chapter 02 - The Vanishing Glass.mp3'))
          .writeAsBytes(ch2Bytes);
      await File(p.join(bookDir.path, 'Chapter 01 - The Boy Who Lived.mp3'))
          .writeAsBytes(ch1Bytes);
      final coverFile = File(
        p.join(bookDir.path, "HP01 Harry Potter And The Philosopher's Stone.jpg"),
      );
      await coverFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

      const root = LibraryRoot(id: 'r1', path: '', label: 'Audiobooks');
      final scanner = LibraryScanner(
        db: db,
        coverCacheDirPath: p.join(tempDir.path, 'cache'),
      );
      final actualRoot = LibraryRoot(
        id: root.id,
        path: tempDir.path,
        label: root.label,
      );
      await db.upsertLibraryRoot(actualRoot);

      final count = await scanner.scanRoot(actualRoot, cleanAlbumPrefixes: true);
      expect(count, 1);

      final books = await db.getAllBooksWithDetails();
      expect(books.length, 1);
      final book = books.first;
      expect(book.book.displayTitle, "Harry Potter And The Philosopher's Stone");
      expect(book.book.seriesName, 'HP');
      expect(book.book.seriesIndex, '1');
      expect(book.book.narrator, 'Jim Dale');
      expect(book.book.coverPath, coverFile.path);
      expect(book.chapters.length, 2);
      expect(book.chapters[0].title, 'Chapter 01 - The Boy Who Lived');
      expect(book.chapters[1].title, 'Chapter 02 - The Vanishing Glass');
      expect(book.book.totalDurationMs, 210000);
    });

    test('parses single-file MP3 with ID3 CHAP frames', () async {
      final file = File(p.join(tempDir.path, 'single_chap.mp3'));
      final bytes = _buildId3v23File([
        _id3TextFrame('TALB', 'The Hobbit'),
        _id3TextFrame('TPE2', 'J.R.R. Tolkien'),
        _id3TextFrame('TPE1', 'Andy Serkis'),
        _id3TextFrame('TLEN', '300000'),
        _id3ChapFrame('chp0', 0, 100000, 'An Unexpected Party'),
        _id3ChapFrame('chp1', 100000, 300000, 'Roast Mutton'),
      ]);
      await file.writeAsBytes(bytes);

      final meta = await AudioMetadataParser.parseFile(file.path);
      expect(meta.album, 'The Hobbit');
      expect(meta.chapters.length, 2);
      expect(meta.chapters[0].title, 'An Unexpected Party');
      expect(meta.chapters[1].durationMs, 200000);
    });

    test('saves playback spot and bookmarks atomically', () async {
      const root = LibraryRoot(id: 'r1', path: '/tmp', label: 'Temp');
      await db.upsertLibraryRoot(root);
      const book = Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 120000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'abc',
        addedAtMs: 1,
      );
      const ch = Chapter(
        id: 'c1',
        bookId: 'b1',
        indexNum: 0,
        title: 'Chapter 1',
        filePath: '/tmp/01.mp3',
        startOffsetMs: 0,
        durationMs: 120000,
      );
      await db.upsertScannedBook(book, [ch]);
      await db.savePlaybackState(
        const PlaybackStateRecord(
          bookId: 'b1',
          currentChapterId: 'c1',
          positionInChapterMs: 42000,
          globalPositionMs: 42000,
          lastPlayedAtMs: 1000,
        ),
      );
      await db.insertBookmark(
        const Bookmark(
          id: 'bm1',
          bookId: 'b1',
          chapterId: 'c1',
          positionInChapterMs: 42000,
          globalPositionMs: 42000,
          note: 'Key plot reveal',
          createdAtMs: 1001,
        ),
      );

      final loaded = await db.getBookWithDetails('b1');
      expect(loaded, isNotNull);
      expect(loaded!.playbackState?.globalPositionMs, 42000);
      expect(loaded.bookmarks.length, 1);
      expect(loaded.bookmarks.first.note, 'Key plot reveal');

      final recent = await db.getMostRecentlyPlayedBook();
      expect(recent, isNotNull);
      expect(recent!.book.id, 'b1');
      expect(recent.playbackState?.globalPositionMs, 42000);
    });

    Future<Directory> writeBook(String folder, String album) async {
      final dir = Directory(p.join(tempDir.path, folder));
      await dir.create(recursive: true);
      await File(p.join(dir.path, '01.mp3')).writeAsBytes(_buildId3v23File([
        _id3TextFrame('TIT2', 'Chapter 1'),
        _id3TextFrame('TALB', album),
        _id3TextFrame('TLEN', '60000'),
      ]));
      return dir;
    }

    test('rescan of an empty-looking root keeps books, progress and bookmarks',
        () async {
      final bookDir = await writeBook('Dune', 'Dune');
      final root = LibraryRoot(id: 'r1', path: tempDir.path, label: 'Books');
      await db.upsertLibraryRoot(root);
      final scanner = LibraryScanner(
        db: db,
        coverCacheDirPath: p.join(tempDir.path, '.cache'),
      );
      expect(await scanner.scanRoot(root, cleanAlbumPrefixes: true), 1);

      final book = (await db.getAllBooksWithDetails()).single;
      await db.insertBookmark(Bookmark(
        id: 'bm1',
        bookId: book.book.id,
        chapterId: book.chapters.first.id,
        positionInChapterMs: 5000,
        globalPositionMs: 5000,
        note: 'keep me',
        createdAtMs: 1,
      ));

      // Simulate an unmounted card / lost media access: folder exists, looks empty.
      await bookDir.delete(recursive: true);
      await expectLater(
        scanner.scanRoot(root, cleanAlbumPrefixes: true),
        throwsA(isA<FileSystemException>()),
      );

      final kept = await db.getAllBooksWithDetails();
      expect(kept, hasLength(1));
      expect(kept.single.bookmarks.single.note, 'keep me');
    });

    test('rescan still removes a book that is really gone', () async {
      await writeBook('Dune', 'Dune');
      final hobbitDir = await writeBook('Hobbit', 'The Hobbit');
      final root = LibraryRoot(id: 'r1', path: tempDir.path, label: 'Books');
      await db.upsertLibraryRoot(root);
      final scanner = LibraryScanner(
        db: db,
        coverCacheDirPath: p.join(tempDir.path, '.cache'),
      );
      expect(await scanner.scanRoot(root, cleanAlbumPrefixes: true), 2);

      await hobbitDir.delete(recursive: true);
      expect(await scanner.scanRoot(root, cleanAlbumPrefixes: true), 1);
      final titles = [
        for (final b in await db.getAllBooksWithDetails()) b.book.displayTitle,
      ];
      expect(titles, ['Dune']);
    });

    group('unreadable files', () {
      // Every file whose name is in [locked] fails as if the card dropped out.
      final locked = <String>{};
      late LibraryScanner scanner;
      late LibraryRoot root;

      Future<void> addPart(Directory dir, int n, String album) =>
          File(p.join(dir.path, '0$n.mp3')).writeAsBytes(_buildId3v23File([
            _id3TextFrame('TIT2', 'Chapter $n'),
            _id3TextFrame('TALB', album),
            _id3TextFrame('TLEN', '60000'),
          ]));

      setUp(() async {
        locked.clear();
        root = LibraryRoot(id: 'r1', path: tempDir.path, label: 'Books');
        await db.upsertLibraryRoot(root);
        scanner = LibraryScanner(
          db: db,
          coverCacheDirPath: p.join(tempDir.path, '.cache'),
          readMetadata: (path) {
            if (locked.contains(p.basename(path))) {
              throw UnreadableAudioFileException(path, 'locked');
            }
            return AudioMetadataParser.parseFile(path);
          },
          readCue: (path) {
            if (locked.contains(p.basename(path))) {
              throw FileSystemException('locked', path);
            }
            return CueParser.parseFile(path);
          },
        );
      });

      test('never blank out or delete an existing book, and recover later',
          () async {
        final dir = await writeBook('dune_folder', 'Dune');
        await addPart(dir, 2, 'Dune');
        await scanner.scanRoot(root, cleanAlbumPrefixes: true);
        final before = (await db.getAllBooksWithDetails()).single;
        expect(before.chapters, hasLength(2));

        locked.add('02.mp3');
        await scanner.scanRoot(
          root,
          cleanAlbumPrefixes: true,
          forceFullRescan: true,
        );
        expect(scanner.unreadableDirs, {dir.path});
        final during = (await db.getAllBooksWithDetails()).single;
        expect(during.book.id, before.book.id);
        expect(during.book.displayTitle, 'Dune');
        expect(
          [for (final c in during.chapters) c.title],
          ['Chapter 1', 'Chapter 2'],
        );
        expect(during.book.totalDurationMs, 120000);

        locked.clear();
        await addPart(dir, 3, 'Dune');
        await scanner.scanRoot(root, cleanAlbumPrefixes: true);
        expect(scanner.unreadableDirs, isEmpty);
        expect(
          (await db.getAllBooksWithDetails()).single.chapters,
          hasLength(3),
        );
      });

      test('a CUE book keeps its chapters and is not imported twice', () async {
        final dir = await writeBook('cue_folder', 'Cue Book');
        await File(p.join(dir.path, '01.cue')).writeAsString(
          'TITLE "Cue Book"\nFILE "01.mp3" MP3\n'
          '  TRACK 01 AUDIO\n    TITLE "One"\n    INDEX 01 00:00:00\n'
          '  TRACK 02 AUDIO\n    TITLE "Two"\n    INDEX 01 00:30:00\n',
        );
        await scanner.scanRoot(root, cleanAlbumPrefixes: true);
        final before = (await db.getAllBooksWithDetails()).single;
        expect(before.chapters, hasLength(2));

        locked.add('01.cue');
        // Keep one book readable so the empty-root guard isn't what saves us.
        await writeBook('other', 'Other');
        await scanner.scanRoot(root, cleanAlbumPrefixes: true);
        final skipped = await scanner.reparseBooks(
          [before],
          cleanAlbumPrefixes: true,
        );

        expect(skipped, [before.book.displayTitle]);
        final after = await db.getAllBooksWithDetails();
        expect(after, hasLength(2));
        final cue = after.singleWhere((b) => b.book.id == before.book.id);
        expect(cue.book.formatKind, AudiobookFormat.cueSheet);
        expect(cue.chapters, hasLength(2));
      });

      test('re-reading tags with a part missing does not drop chapters',
          () async {
        final dir = await writeBook('dune_folder', 'Dune');
        await addPart(dir, 2, 'Dune');
        await scanner.scanRoot(root, cleanAlbumPrefixes: true);
        final before = (await db.getAllBooksWithDetails()).single;

        await File(p.join(dir.path, '02.mp3')).delete();
        expect(
          await scanner.reparseBooks([before], cleanAlbumPrefixes: true),
          ['Dune'],
        );
        expect(
          (await db.getAllBooksWithDetails()).single.chapters,
          hasLength(2),
        );
      });

      test('a missing library folder is an error, not zero books', () {
        expect(
          scanner.scanRoot(
            LibraryRoot(
              id: 'gone',
              path: p.join(tempDir.path, 'gone'),
              label: 'Gone',
            ),
            cleanAlbumPrefixes: true,
          ),
          throwsA(isA<FileSystemException>()),
        );
      });

      test('parseFile separates unreadable files from bad tags', () async {
        await expectLater(
          AudioMetadataParser.parseFile(p.join(tempDir.path, 'nope.mp3')),
          throwsA(isA<UnreadableAudioFileException>()),
        );
        final junk = File(p.join(tempDir.path, 'junk.m4b'));
        await junk.writeAsBytes(List.filled(64, 0xFF));
        expect((await AudioMetadataParser.parseFile(junk.path)).album, isNull);
      });
    });

    test('books under folders that failed to list are never deleted', () async {
      final root = LibraryRoot(id: 'r1', path: tempDir.path, label: 'Books');
      await db.upsertLibraryRoot(root);
      Book book(String id, String folder) => Book(
            id: id,
            rootId: 'r1',
            rawAlbum: id,
            displayTitle: id,
            folderPath: p.join(tempDir.path, folder),
            totalDurationMs: 1000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: id,
            addedAtMs: 1,
          );
      Chapter chapter(String bookId) => Chapter(
            id: '$bookId-c1',
            bookId: bookId,
            indexNum: 0,
            title: 'Chapter 1',
            filePath: p.join(tempDir.path, '$bookId.mp3'),
            startOffsetMs: 0,
            durationMs: 1000,
          );
      await db.upsertScannedBook(book('nested', p.join('Locked', 'Series', 'B1')), [chapter('nested')]);
      await db.upsertScannedBook(book('locked', 'Locked'), [chapter('locked')]);
      await db.upsertScannedBook(book('gone', 'Gone'), [chapter('gone')]);

      await db.deleteMissingBooksForRoot(
        'r1',
        const {},
        protectedDirs: {p.join(tempDir.path, 'Locked')},
      );

      final ids = {for (final b in await db.getAllBooksWithDetails()) b.book.id};
      expect(ids, {'nested', 'locked'});
    });

    test(
        'parses TXXX narrator, isolates shared-folder covers, and preserves custom overrides across rescans',
        () async {
      final sharedDir = Directory(p.join(tempDir.path, 'SharedBooks'));
      await sharedDir.create(recursive: true);

      // Book A has a named sidecar; generic cover.jpg also exists in sharedDir.
      await File(p.join(sharedDir.path, 'cover.jpg'))
          .writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
      final bookACover = File(p.join(sharedDir.path, 'Book Alpha.jpg'));
      await bookACover.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

      await File(p.join(sharedDir.path, 'alpha.mp3')).writeAsBytes(
        _buildId3v23File([
          _id3TextFrame('TALB', 'Book Alpha'),
          _id3TextFrame('TPE1', 'Author One'),
          _id3TxxxFrame('NARRATOR', 'Narrator One'),
          _id3TextFrame('TLEN', '60000'),
          _id3ChapFrame('c0', 0, 60000, 'Chapter 1'),
        ]),
      );

      // Book B is in the same folder with embedded art and no sidecar.
      await File(p.join(sharedDir.path, 'beta.mp3')).writeAsBytes(
        _buildId3v23File([
          _id3TextFrame('TALB', 'Book Beta'),
          _id3TextFrame('TPE2', 'Author Two'),
          _id3TextFrame('TPE1', 'Narrator Two'),
          _id3ApicFrame([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]),
          _id3TextFrame('TLEN', '60000'),
          _id3ChapFrame('c0', 0, 60000, 'Chapter 1'),
        ]),
      );

      final root = LibraryRoot(
        id: 'r1',
        path: tempDir.path,
        label: 'Audiobooks',
      );
      await db.upsertLibraryRoot(root);
      final cacheDir = p.join(tempDir.path, 'cache');
      final scanner = LibraryScanner(db: db, coverCacheDirPath: cacheDir);

      final count1 = await scanner.scanRoot(root, cleanAlbumPrefixes: true);
      expect(count1, 2);

      final books = await db.getAllBooksWithDetails();
      final alpha =
          books.firstWhere((b) => b.book.displayTitle == 'Book Alpha');
      final beta = books.firstWhere((b) => b.book.displayTitle == 'Book Beta');

      expect(alpha.book.author, 'Author One');
      expect(alpha.book.narrator, 'Narrator One');
      expect(alpha.book.coverPath, bookACover.path);

      expect(beta.book.author, 'Author Two');
      expect(beta.book.narrator, 'Narrator Two');
      // Must use embedded cached art, not generic cover.jpg or Book Alpha.jpg
      expect(beta.book.coverPath, isNotNull);
      expect(p.dirname(beta.book.coverPath!), cacheDir);

      // Incremental rescan returns same count and keeps hash intact
      final count2 = await scanner.scanRoot(root, cleanAlbumPrefixes: true);
      expect(count2, 2);

      // Custom metadata override persists across forced rescan
      await db.updateBookMetadata(
        bookId: alpha.book.id,
        displayTitle: 'Custom Alpha Title',
        author: 'Custom Author',
        narrator: 'Custom Narrator',
        seriesName: 'MySeries',
        seriesIndex: '1',
        coverPath: null,
        hasCustomMetadata: true,
      );

      await scanner.scanRoot(
        root,
        cleanAlbumPrefixes: true,
        forceFullRescan: true,
      );
      final reloaded = await db.getBookWithDetails(alpha.book.id);
      expect(reloaded!.book.displayTitle, 'Custom Alpha Title');
      expect(reloaded.book.author, 'Custom Author');
      expect(reloaded.book.narrator, 'Custom Narrator');
      expect(reloaded.book.seriesName, 'MySeries');
      expect(reloaded.book.seriesIndex, '1');
      expect(reloaded.book.coverPath, isNull);
      expect(reloaded.book.hasCustomMetadata, isTrue);
    });

    test('parses TXXX series and series_part into scanned book records',
        () async {
      final bookDir = Directory(
        p.join(tempDir.path, 'Jennifer Lynn Barnes', 'The Inheritance Games'),
      );
      await bookDir.create(recursive: true);

      final mp3File = File(
        p.join(bookDir.path, '0.5 - The Same Backward as Forward.mp3'),
      );
      await mp3File.writeAsBytes(
        _buildId3v23File([
          _id3TextFrame('TALB', 'The Same Backward as Forward'),
          _id3TextFrame('TIT2', 'The Same Backward as Forward'),
          _id3TextFrame('TPE2', 'Jennifer Lynn Barnes'),
          _id3TextFrame('TPE1', 'Christie Moreau'),
          _id3TxxxFrame('NARRATOR', 'Christie Moreau'),
          _id3TxxxFrame('SERIES', 'The Inheritance Games'),
          _id3TxxxFrame('SERIES_PART', '0.5'),
          _id3TextFrame('TLEN', '60000'),
          _id3ChapFrame('ch0', 0, 60000, 'Chapter 1'),
        ]),
      );

      final parsedMeta = await AudioMetadataParser.parseFile(mp3File.path);
      expect(parsedMeta.seriesName, 'The Inheritance Games');
      expect(parsedMeta.seriesIndex, '0.5');

      final root = LibraryRoot(
        id: 'r_series',
        path: tempDir.path,
        label: 'Series Test',
      );
      await db.upsertLibraryRoot(root);
      final scanner = LibraryScanner(
        db: db,
        coverCacheDirPath: p.join(tempDir.path, 'cache'),
      );

      final count = await scanner.scanRoot(root, cleanAlbumPrefixes: true);
      expect(count, 1);

      final books = await db.getAllBooksWithDetails();
      expect(books.length, 1);
      final scanned = books.first.book;
      expect(scanned.displayTitle, 'The Same Backward as Forward');
      expect(scanned.author, 'Jennifer Lynn Barnes');
      expect(scanned.narrator, 'Christie Moreau');
      expect(scanned.seriesName, 'The Inheritance Games');
      expect(scanned.seriesIndex, '0.5');
    });
  });
}
