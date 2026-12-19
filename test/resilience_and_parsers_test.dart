import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/core/utils/time_format.dart';
import 'package:vellum/features/library/library_scanner.dart';
import 'package:vellum/features/library/metadata_parser.dart';
import 'package:vellum/features/player/book_timeline.dart';

Uint8List _be32(int v) => Uint8List.fromList([
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);

Uint8List _be64(int v) => Uint8List.fromList([
      (v >> 56) & 0xFF,
      (v >> 48) & 0xFF,
      (v >> 40) & 0xFF,
      (v >> 32) & 0xFF,
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);

Uint8List _le32(int v) => Uint8List.fromList([
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
    ]);

Uint8List _le64(int v) => Uint8List.fromList([
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
      (v >> 32) & 0xFF,
      (v >> 40) & 0xFF,
      (v >> 48) & 0xFF,
      (v >> 56) & 0xFF,
    ]);

Uint8List _sync32(int v) => Uint8List.fromList([
      (v >> 21) & 0x7F,
      (v >> 14) & 0x7F,
      (v >> 7) & 0x7F,
      v & 0x7F,
    ]);

Uint8List _mp4Box(String type, List<int> payload) {
  final size = 8 + payload.length;
  return Uint8List.fromList([
    ..._be32(size),
    ...latin1.encode(type),
    ...payload,
  ]);
}

Uint8List _mp4IlstText(String atom, String value) {
  final valBytes = utf8.encode(value);
  final data = _mp4Box('data', [
    0x00, 0x00, 0x00, 0x01, // UTF-8
    0x00, 0x00, 0x00, 0x00,
    ...valBytes,
  ]);
  return _mp4Box(atom, data);
}

Uint8List _mp4Freeform(String name, String value) {
  final mean = _mp4Box('mean', [0, 0, 0, 0, ...ascii.encode('com.apple.iTunes')]);
  final nameBox = _mp4Box('name', [0, 0, 0, 0, ...utf8.encode(name)]);
  final data = _mp4Box('data', [
    0, 0, 0, 1,
    0, 0, 0, 0,
    ...utf8.encode(value),
  ]);
  return _mp4Box('----', [...mean, ...nameBox, ...data]);
}

Uint8List _vorbisCommentBlock(Map<String, String> tags) {
  final b = BytesBuilder();
  final vendor = utf8.encode('VellumTest');
  b.add(_le32(vendor.length));
  b.add(vendor);
  b.add(_le32(tags.length));
  for (final e in tags.entries) {
    final kv = utf8.encode('${e.key}=${e.value}');
    b.add(_le32(kv.length));
    b.add(kv);
  }
  return b.takeBytes();
}

Uint8List _oggPage(int granule, int serial, int seq, List<Uint8List> packets) {
  final segTable = <int>[];
  final body = BytesBuilder();
  for (final pkt in packets) {
    var rem = pkt.length;
    var offset = 0;
    while (rem >= 255) {
      segTable.add(255);
      body.add(Uint8List.sublistView(pkt, offset, offset + 255));
      offset += 255;
      rem -= 255;
    }
    segTable.add(rem);
    body.add(Uint8List.sublistView(pkt, offset));
  }
  return Uint8List.fromList([
    ...ascii.encode('OggS'),
    0x00, // version
    0x00, // flags
    ..._le64(granule),
    ..._le32(serial),
    ..._le32(seq),
    0x00, 0x00, 0x00, 0x00, // crc
    segTable.length,
    ...segTable,
    ...body.takeBytes(),
  ]);
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('vellum_resilience_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('DB persistence & migration resilience', () {
    test('upsertLibraryRoot & upsertScannedBook preserve playback and bookmarks',
        () async {
      final db = await VellumDatabase.open(
        customPath: p.join(tempDir.path, 'preserve.db'),
      );
      addTearDown(db.close);

      const root = LibraryRoot(id: 'r1', path: '/audiobooks', label: 'Books');
      await db.upsertLibraryRoot(root);

      final book = Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Original Album',
        displayTitle: 'Original Title',
        author: 'Author A',
        folderPath: '/audiobooks/b1',
        totalDurationMs: 120000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h1',
        addedAtMs: 123456,
      );
      final chapters = [
        const Chapter(
          id: 'ch1',
          bookId: 'b1',
          indexNum: 0,
          title: 'Ch 1',
          filePath: '/audiobooks/b1/01.mp3',
          startOffsetMs: 0,
          durationMs: 60000,
        ),
        const Chapter(
          id: 'ch2',
          bookId: 'b1',
          indexNum: 1,
          title: 'Ch 2',
          filePath: '/audiobooks/b1/02.mp3',
          startOffsetMs: 60000,
          durationMs: 60000,
        ),
      ];
      await db.upsertScannedBook(book, chapters);
      await db.savePlaybackState(
        const PlaybackStateRecord(
          bookId: 'b1',
          currentChapterId: 'ch2',
          positionInChapterMs: 15000,
          globalPositionMs: 75000,
          lastPlayedAtMs: 999,
        ),
      );
      await db.insertBookmark(
        const Bookmark(
          id: 'bm1',
          bookId: 'b1',
          chapterId: 'ch2',
          positionInChapterMs: 15000,
          globalPositionMs: 75000,
          note: 'Important spot',
          createdAtMs: 1000,
        ),
      );

      // Re-upsert root and rescan book with updated hash/metadata
      await db.upsertLibraryRoot(
        const LibraryRoot(id: 'r1', path: '/audiobooks', label: 'Updated'),
      );
      await db.upsertScannedBook(
        const Book(
          id: 'b1',
          rootId: 'r1',
          rawAlbum: 'Original Album',
          displayTitle: 'Refreshed Title',
          author: 'Author A',
          folderPath: '/audiobooks/b1',
          totalDurationMs: 120000,
          formatKind: AudiobookFormat.multiFile,
          contentHash: 'h2',
          addedAtMs: 999999,
        ),
        chapters,
      );

      final details = await db.getBookWithDetails('b1');
      expect(details, isNotNull);
      expect(details!.book.addedAtMs, 123456);
      expect(details.book.displayTitle, 'Refreshed Title');
      expect(details.playbackState?.globalPositionMs, 75000);
      expect(details.bookmarks.length, 1);
      expect(details.bookmarks.first.note, 'Important spot');
    });

    test('v4 -> v7 migration preserves bookmarks, defaults speed, and creates indexes', () async {
      final dbPath = p.join(tempDir.path, 'v4_to_v6.db');
      final rawDb = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 4,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE library_roots (
                id TEXT PRIMARY KEY, path TEXT NOT NULL, label TEXT NOT NULL,
                source_type TEXT NOT NULL DEFAULT 'local'
              )
            ''');
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY, root_id TEXT NOT NULL, raw_album TEXT NOT NULL,
                display_title TEXT NOT NULL, author TEXT, narrator TEXT,
                series_name TEXT, series_index TEXT, cover_path TEXT,
                folder_path TEXT NOT NULL, total_duration_ms INTEGER NOT NULL DEFAULT 0,
                format_kind TEXT NOT NULL, content_hash TEXT NOT NULL,
                has_custom_metadata INTEGER NOT NULL DEFAULT 0,
                added_at_ms INTEGER NOT NULL DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE chapters (
                id TEXT PRIMARY KEY, book_id TEXT NOT NULL, index_num INTEGER NOT NULL,
                title TEXT NOT NULL, file_path TEXT NOT NULL,
                start_offset_ms INTEGER NOT NULL DEFAULT 0,
                duration_ms INTEGER NOT NULL DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE playback_states (
                book_id TEXT PRIMARY KEY, current_chapter_id TEXT NOT NULL,
                position_in_chapter_ms INTEGER NOT NULL DEFAULT 0,
                global_position_ms INTEGER NOT NULL DEFAULT 0,
                last_played_at_ms INTEGER NOT NULL DEFAULT 0,
                is_finished INTEGER NOT NULL DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE bookmarks (
                id TEXT PRIMARY KEY, book_id TEXT NOT NULL, chapter_id TEXT NOT NULL,
                position_in_chapter_ms INTEGER NOT NULL DEFAULT 0,
                global_position_ms INTEGER NOT NULL DEFAULT 0,
                note TEXT NOT NULL DEFAULT '', created_at_ms INTEGER NOT NULL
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
            await db.insert('library_roots', {'id': 'r1', 'path': '/b', 'label': 'B'});
            await db.insert('books', {
              'id': 'bk1', 'root_id': 'r1', 'raw_album': 'Album',
              'display_title': 'Book One', 'folder_path': '/b/bk1',
              'total_duration_ms': 1000, 'format_kind': 'm4b',
              'content_hash': 'h', 'added_at_ms': 42,
            });
            await db.insert('playback_states', {
              'book_id': 'bk1', 'current_chapter_id': 'c1',
              'position_in_chapter_ms': 50, 'global_position_ms': 50,
              'last_played_at_ms': 99,
            });
            await db.insert('bookmarks', {
              'id': 'bm_v4', 'book_id': 'bk1', 'chapter_id': 'c1',
              'position_in_chapter_ms': 10, 'global_position_ms': 10,
              'note': 'Kept', 'created_at_ms': 99,
            });
          },
        ),
      );
      await rawDb.close();

      final upgraded = await VellumDatabase.open(customPath: dbPath);

      final book = await upgraded.getBookWithDetails('bk1');
      expect(book, isNotNull);
      expect(book!.bookmarks.single.note, 'Kept');
      expect(book.playbackState?.playbackSpeed, 1.0);

      await upgraded.savePlaybackState(
        const PlaybackStateRecord(
          bookId: 'bk1',
          currentChapterId: 'c1',
          positionInChapterMs: 50,
          globalPositionMs: 50,
          lastPlayedAtMs: 120,
          playbackSpeed: 1.75,
        ),
      );
      final afterSpeed = await upgraded.getBookWithDetails('bk1');
      expect(afterSpeed!.playbackState?.playbackSpeed, 1.75);

      final initialSettings = await upgraded.getSettings();
      expect(initialSettings.listenerName, 'Listener');
      expect(initialSettings.groupRelayUrl, isNull);
      await upgraded.saveSettings(
        initialSettings.copyWith(
          listenerName: 'Maya',
          groupRelayUrl: 'https://vellum-relay.example.workers.dev',
        ),
      );
      final updatedSettings = await upgraded.getSettings();
      expect(updatedSettings.listenerName, 'Maya');
      expect(
        updatedSettings.groupRelayUrl,
        'https://vellum-relay.example.workers.dev',
      );
      await upgraded.close();

      final verifyDb = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      addTearDown(verifyDb.close);
      final rawCheck = await verifyDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
      );
      expect(
        rawCheck.map((r) => r['name']).toSet(),
        containsAll([
          'idx_books_root_id',
          'idx_chapters_book_index',
          'idx_bookmarks_book_created',
          'idx_playback_states_last_played',
        ]),
      );
    });

    test('scanRoot does not wipe books when root folder listing fails', () async {
      final db = await VellumDatabase.open(
        customPath: p.join(tempDir.path, 'guard.db'),
      );
      addTearDown(db.close);

      final missingPath = p.join(tempDir.path, 'unmounted_sd_card');
      final root = LibraryRoot(id: 'r_sd', path: missingPath, label: 'SD');
      await db.upsertLibraryRoot(root);
      await db.upsertScannedBook(
        Book(
          id: 'kept_book',
          rootId: 'r_sd',
          rawAlbum: 'Kept',
          displayTitle: 'Kept Book',
          folderPath: p.join(missingPath, 'Kept'),
          totalDurationMs: 5000,
          formatKind: AudiobookFormat.m4b,
          contentHash: 'h',
          addedAtMs: 1,
        ),
        const [],
      );

      final scanner = LibraryScanner(
        db: db,
        coverCacheDirPath: p.join(tempDir.path, 'covers'),
      );
      await expectLater(
        scanner.scanRoot(root, cleanAlbumPrefixes: true),
        throwsA(isA<FileSystemException>()),
      );
      expect(await db.getBookWithDetails('kept_book'), isNotNull);
    });
  });

  group('Audio parsers & formatters', () {
    test('Mp4Parser reads mvhd, ilst tags, ---- custom tags, and chpl chapters',
        () async {
      final mvhdPayload = Uint8List(28);
      mvhdPayload.setRange(12, 16, _be32(1000)); // timescale
      mvhdPayload.setRange(16, 20, _be32(90000)); // duration 90s
      final mvhd = _mp4Box('mvhd', mvhdPayload);

      final ilst = _mp4Box('ilst', [
        ..._mp4IlstText('\u00A9nam', 'Book Title'),
        ..._mp4IlstText('\u00A9alb', 'Series Book 1'),
        ..._mp4IlstText('aART', 'Branden Auth'),
        ..._mp4Freeform('narrator', 'Michael K'),
        ..._mp4Freeform('series', 'Stormlight'),
        ..._mp4Freeform('series_part', '1'),
      ]);
      // FullBox meta (+4 version/flags bytes)
      final meta = _mp4Box('meta', [0, 0, 0, 0, ...ilst]);

      final ch1Name = utf8.encode('Prologue');
      final ch2Name = utf8.encode('Chapter One');
      final chplPayload = BytesBuilder()
        ..add([0, 0, 0, 0]) // FullBox version 0 + flags
        ..addByte(2) // entry count
        ..add(_be64(0))
        ..addByte(ch1Name.length)
        ..add(ch1Name)
        ..add(_be64(30000 * 10000)) // 30s in 100ns units
        ..addByte(ch2Name.length)
        ..add(ch2Name);
      final chpl = _mp4Box('chpl', chplPayload.takeBytes());
      final udta = _mp4Box('udta', [...meta, ...chpl]);
      final moov = _mp4Box('moov', [...mvhd, ...udta]);

      final ftyp = _mp4Box('ftyp', ascii.encode('M4B \x00\x00\x00\x00isom'));
      final file = File(p.join(tempDir.path, 'book.m4b'));
      await file.writeAsBytes([...ftyp, ...moov]);

      final metaOut = await AudioMetadataParser.parseFile(file.path);
      expect(metaOut.title, 'Book Title');
      expect(metaOut.album, 'Series Book 1');
      expect(metaOut.albumArtist, 'Branden Auth');
      expect(metaOut.narrator, 'Michael K');
      expect(metaOut.seriesName, 'Stormlight');
      expect(metaOut.seriesIndex, '1');
      expect(metaOut.durationMs, 90000);
      expect(metaOut.chapters.length, 2);
      expect(metaOut.chapters[0].title, 'Prologue');
      expect(metaOut.chapters[0].durationMs, 30000);
      expect(metaOut.chapters[1].title, 'Chapter One');
      expect(metaOut.chapters[1].durationMs, 60000);
    });

    test('VorbisFlacParser skips leading ID3 on FLAC & reads Ogg Opus pre_skip',
        () async {
      // FLAC with leading ID3v2 header, STREAMINFO, and VORBIS_COMMENT
      final id3 = Uint8List.fromList([
        ...ascii.encode('ID3'), 3, 0, 0,
        ..._sync32(4), 0, 0, 0, 0,
      ]);
      final streamInfo = Uint8List(34);
      // sampleRate 44100 (0xAC44 -> bytes 10..12), totalSamples = 88200 (2s)
      streamInfo[10] = 0x0A;
      streamInfo[11] = 0xC4;
      streamInfo[12] = 0x40;
      streamInfo[15] = 0x01;
      streamInfo[16] = 0x58;
      streamInfo[17] = 0x88;

      final vc = _vorbisCommentBlock({
        'TITLE': 'Elantris',
        'SERIES': 'Cosmere',
        'SERIESPART': '0.5',
        'CHAPTER001': '00:00:00.000',
        'CHAPTER001NAME': 'Start',
      });
      final flacBytes = BytesBuilder()
        ..add(id3)
        ..add(ascii.encode('fLaC'))
        ..addByte(0x00) // STREAMINFO not last
        ..add([(streamInfo.length >> 16) & 0xFF, (streamInfo.length >> 8) & 0xFF, streamInfo.length & 0xFF])
        ..add(streamInfo)
        ..addByte(0x84) // VORBIS_COMMENT is last
        ..add([(vc.length >> 16) & 0xFF, (vc.length >> 8) & 0xFF, vc.length & 0xFF])
        ..add(vc);
      final flacFile = File(p.join(tempDir.path, 'test.flac'));
      await flacFile.writeAsBytes(flacBytes.takeBytes());

      final flacMeta = await AudioMetadataParser.parseFile(flacFile.path);
      expect(flacMeta.title, 'Elantris');
      expect(flacMeta.seriesName, 'Cosmere');
      expect(flacMeta.seriesIndex, '0.5');
      expect(flacMeta.durationMs, 2000);
      expect(flacMeta.chapters.single.durationMs, 2000);

      // Ogg/Opus with pre_skip = 4800 (100ms at 48kHz) and last granule = 52800 -> 1000ms
      final opusHead = Uint8List(19);
      opusHead.setRange(0, 8, ascii.encode('OpusHead'));
      opusHead[10] = 4800 & 0xFF;
      opusHead[11] = (4800 >> 8) & 0xFF;
      final opusTags = Uint8List.fromList([
        ...ascii.encode('OpusTags'),
        ..._vorbisCommentBlock({'TITLE': 'Opus Book', 'NARRATOR': 'Reader X'}),
      ]);
      final oggFile = File(p.join(tempDir.path, 'book.opus'));
      await oggFile.writeAsBytes([
        ..._oggPage(0, 1, 0, [opusHead]),
        ..._oggPage(0, 1, 1, [opusTags]),
        ..._oggPage(52800, 1, 2, [Uint8List.fromList([1, 2, 3])]),
      ]);

      final opusMeta = await AudioMetadataParser.parseFile(oggFile.path);
      expect(opusMeta.title, 'Opus Book');
      expect(opusMeta.narrator, 'Reader X');
      expect(opusMeta.durationMs, 1000);
    });

    test('CueParser handles BOM, Latin-1 fallback, and track PERFORMER fallback',
        () async {
      final cueFile = File(p.join(tempDir.path, 'latin1.cue'));
      await cueFile.writeAsBytes(
        latin1.encode(
          'FILE "book.mp3" MP3\n'
          'TRACK 01 AUDIO\n'
          '  TITLE "Café Prelude"\n'
          '  PERFORMER "José Narrator"\n'
          '  INDEX 1 00:00:00\n'
          'TRACK 02 AUDIO\n'
          '  TITLE "Chapter 2"\n'
          '  INDEX 01 00:30:00\n',
        ),
      );
      final cue = await CueParser.parseFile(cueFile.path, totalAudioDurationMs: 60000);
      expect(cue.performer, 'José Narrator');
      expect(cue.chapters.length, 2);
      expect(cue.chapters[0].title, 'Café Prelude');
      expect(cue.chapters[0].durationMs, 30000);

      final withBom = CueParser.parseString(
        '\uFEFFFILE "x.mp3" MP3\nTRACK 02 AUDIO\n  INDEX 01 00:00:00\nTRACK 01 AUDIO\n  INDEX 01 00:00:00\n',
        totalAudioDurationMs: 10000,
      );
      expect(withBom.chapters.length, 2);
    });

    test('AudioMetadataParser handles malformed WAV fmt chunk safely', () async {
      final wavFile = File(p.join(tempDir.path, 'tiny.wav'));
      await wavFile.writeAsBytes([
        ...ascii.encode('RIFF'),
        ..._le32(36),
        ...ascii.encode('WAVE'),
        ...ascii.encode('fmt '),
        ..._le32(16), // claims 16 bytes but truncated
        1, 0,
      ]);
      final meta = await AudioMetadataParser.parseFile(wavFile.path);
      expect(meta.durationMs, 0);
    });

    test('time_format & BookTimeline handle sub-minute remaining & 0ms chapters',
        () {
      expect(formatHumanRemaining(0), 'Done');
      expect(formatHumanRemaining(30000), '< 1m left');
      expect(formatHumanRemaining(60000), '1m left');
      expect(formatHumanRemaining(3660000), '1h 1m left');
      expect(naturalCompare('Item 99999999999999999999', 'Item 2'), greaterThan(0));

      final timeline = BookTimeline([
        const Chapter(
          id: 'c1',
          bookId: 'b1',
          indexNum: 0,
          title: 'First',
          filePath: 'single.m4b',
          startOffsetMs: 0,
          durationMs: 0,
        ),
        const Chapter(
          id: 'c2',
          bookId: 'b1',
          indexNum: 1,
          title: 'Second',
          filePath: 'single.m4b',
          startOffsetMs: 10000,
          durationMs: 20000,
        ),
        const Chapter(
          id: 'c3',
          bookId: 'b1',
          indexNum: 2,
          title: 'Third',
          filePath: 'single.m4b',
          startOffsetMs: 30000,
          durationMs: 30000,
        ),
      ]);
      final pos = timeline.fromGlobalMs(35000);
      expect(pos.chapterIndex, 2);
      expect(pos.positionInChapterMs, 5000);
    });
  });
}
