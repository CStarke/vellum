import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/player/android_auto_library.dart';
import 'package:vellum/features/player/cover_uri_signer.dart';

BookWithDetails _makeBook({
  required String id,
  required String title,
  String? author,
  String? narrator,
  String? seriesName,
  String? seriesIndex,
  String? coverPath,
  int totalDurationMs = 3600000,
  int addedAtMs = 1000,
  int? lastPlayedAtMs,
  int globalPositionMs = 0,
  bool isFinished = false,
  bool hasChapter = true,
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
      folderPath: '/books/$id',
      coverPath: coverPath,
      totalDurationMs: totalDurationMs,
      formatKind: AudiobookFormat.multiFile,
      contentHash: 'hash-$id',
      addedAtMs: addedAtMs,
    ),
    chapters: hasChapter
        ? [
            Chapter(
              id: '$id-c1',
              bookId: id,
              indexNum: 0,
              title: 'Chapter 1',
              filePath: '/books/$id/01.mp3',
              startOffsetMs: 0,
              durationMs: totalDurationMs,
            ),
          ]
        : const [],
    playbackState: lastPlayedAtMs == null
        ? null
        : PlaybackStateRecord(
            bookId: id,
            currentChapterId: '$id-c1',
            positionInChapterMs: globalPositionMs,
            globalPositionMs: globalPositionMs,
            lastPlayedAtMs: lastPlayedAtMs,
            isFinished: isFinished,
          ),
  );
}

void main() {
  group('AndroidAutoLibrary', () {
    final library = AndroidAutoLibrary(
      artUriResolver: (path) =>
          resolveCoverArtUri(path, useAndroidProvider: true),
    );

    final sampleBooks = [
      _makeBook(
        id: 'hp-2',
        title: 'Chamber of Secrets',
        author: 'J.K. Rowling',
        narrator: 'Stephen Fry',
        seriesName: 'Harry Potter',
        seriesIndex: '2',
        coverPath: '/cache/covers/hp2.jpg',
        addedAtMs: 200,
        lastPlayedAtMs: 5000,
        globalPositionMs: 1200000,
      ),
      _makeBook(
        id: 'hp-1',
        title: "Philosopher's Stone",
        author: 'J.K. Rowling',
        narrator: 'Stephen Fry',
        seriesName: 'Harry Potter',
        seriesIndex: '1',
        coverPath: '/cache/covers/hp1.jpg',
        addedAtMs: 100,
        lastPlayedAtMs: 9000,
        isFinished: true,
      ),
      _makeBook(
        id: 'dune',
        title: 'Dune',
        author: 'Frank Herbert',
        seriesName: 'Dune Chronicles',
        seriesIndex: '1',
        coverPath: '/books/dune/cover.jpg',
        addedAtMs: 300,
        lastPlayedAtMs: 8000,
        globalPositionMs: 600000,
      ),
      _makeBook(
        id: 'hobbit',
        title: 'The Hobbit',
        author: 'J.R.R. Tolkien',
        addedAtMs: 400,
      ),
      _makeBook(
        id: 'empty',
        title: 'No Chapters Book',
        hasChapter: false,
      ),
    ];

    test('root returns 4 non-playable tabs and recent returns unfinished top', () {
      final rootChildren = library.getChildren(sampleBooks, AndroidAutoLibrary.rootId);
      expect(
        rootChildren.map((m) => m.id).toList(),
        [
          AndroidAutoLibrary.continueTabId,
          AndroidAutoLibrary.booksTabId,
          AndroidAutoLibrary.seriesTabId,
          AndroidAutoLibrary.authorsTabId,
        ],
      );
      expect(rootChildren.every((m) => m.playable == false), isTrue);

      // Recent should pick Dune (8000, unfinished), skipping finished Philosopher's Stone (9000).
      final recent = library.getChildren(sampleBooks, AndroidAutoLibrary.recentId);
      expect(recent.length, 1);
      expect(recent.first.id, AndroidAutoLibrary.bookMediaId('dune'));
      expect(recent.first.playable, isTrue);
    });

    test('Continue tab orders unfinished books by lastPlayedAtMs and omits finished/empty', () {
      final cont =
          library.getChildren(sampleBooks, AndroidAutoLibrary.continueTabId);
      expect(
        cont.map((m) => AndroidAutoLibrary.parseBookId(m.id)).toList(),
        ['dune', 'hp-2'],
      );
      expect(cont.first.displayDescription, '50m left');

      // Fresh library with no playback falls back to recently added playable books.
      final fresh = [
        _makeBook(id: 'b1', title: 'Alpha', addedAtMs: 10),
        _makeBook(id: 'b2', title: 'Beta', addedAtMs: 20),
      ];
      final freshCont =
          library.getChildren(fresh, AndroidAutoLibrary.continueTabId);
      expect(
        freshCont.map((m) => AndroidAutoLibrary.parseBookId(m.id)).toList(),
        ['b2', 'b1'],
      );
    });

    test('Series and Authors folders browse cleanly and sort series books in order', () {
      final seriesFolders =
          library.getChildren(sampleBooks, AndroidAutoLibrary.seriesTabId);
      expect(
        seriesFolders.map((m) => m.title).toList(),
        ['Dune Chronicles', 'Harry Potter', 'Standalone'],
      );
      expect(seriesFolders[1].displaySubtitle, '2 books');
      expect(seriesFolders[1].artUri?.scheme, 'content');
      expect(seriesFolders[1].artUri?.host, 'dev.vellum.vellum.covers');

      final hpBooks = library.getChildren(sampleBooks, seriesFolders[1].id);
      expect(
        hpBooks.map((m) => m.title).toList(),
        ["Philosopher's Stone", 'Chamber of Secrets'],
      );

      final authorFolders =
          library.getChildren(sampleBooks, AndroidAutoLibrary.authorsTabId);
      expect(
        authorFolders.map((m) => m.title).toList(),
        ['Frank Herbert', 'J.K. Rowling', 'J.R.R. Tolkien'],
      );
    });

    test('search ranks matches and playFromSearch resolves empty query to recent', () {
      final potterMatches = library.search(sampleBooks, 'harry stephen');
      expect(potterMatches.length, 2);
      expect(
        potterMatches.map((m) => m.title).toList(),
        ['Chamber of Secrets', "Philosopher's Stone"],
      );

      final duneBest = library.findBestBookForSearch(sampleBooks, 'dune');
      expect(duneBest?.book.id, 'dune');

      final emptyQueryBest = library.findBestBookForSearch(sampleBooks, '   ');
      expect(emptyQueryBest?.book.id, 'dune');
    });

    test('getMediaItem and resolveCoverArtUri handle IDs and schemes properly', () {
      final bookId = AndroidAutoLibrary.bookMediaId('hp-2');
      expect(AndroidAutoLibrary.parseBookId(bookId), 'hp-2');

      final item = library.getMediaItem(sampleBooks, bookId);
      expect(item?.title, 'Chamber of Secrets');
      expect(item?.album, 'Harry Potter • #2');
      expect(item?.artist, 'J.K. Rowling • Read by Stephen Fry');
      expect(
        item?.artUri,
        Uri(
          scheme: 'content',
          host: 'dev.vellum.vellum.covers',
          path: '/cover',
          queryParameters: {'path': '/cache/covers/hp2.jpg'},
        ),
      );

      final desktopUri =
          resolveCoverArtUri('/covers/a.jpg', useAndroidProvider: false);
      expect(desktopUri?.scheme, 'file');
    });

    test('content cover URIs carry an HMAC signature of the exact path', () {
      final key = List<int>.generate(32, (i) => i);
      CoverUriSigner.setKeyForTesting(key);
      addTearDown(() => CoverUriSigner.setKeyForTesting(null));

      const path = '/storage/emulated/0/Audiobooks/Dune/cover.jpg';
      final uri = resolveCoverArtUri('  $path ', useAndroidProvider: true)!;
      expect(uri.queryParameters['path'], path);
      // Must match CoverArtProvider.kt: hex HMAC-SHA256(key, utf8(path)).
      expect(
        uri.queryParameters['sig'],
        Hmac(sha256, key).convert(utf8.encode(path)).toString(),
      );
      // A different path never shares the signature.
      final other = resolveCoverArtUri('/storage/emulated/0/DCIM/me.jpg',
          useAndroidProvider: true)!;
      expect(other.queryParameters['sig'], isNot(uri.queryParameters['sig']));
    });

    test('signer creates a 32-byte key once and reuses it', () async {
      final dir = await Directory.systemTemp.createTemp('vellum_sig_');
      addTearDown(() async {
        CoverUriSigner.setKeyForTesting(null);
        await dir.delete(recursive: true);
      });
      await CoverUriSigner.init(dir.path);
      final keyFile = File(p.join(dir.path, CoverUriSigner.keyFileName));
      final first = await keyFile.readAsBytes();
      expect(first, hasLength(32));
      final sig = CoverUriSigner.sign('/a.jpg');

      await CoverUriSigner.init(dir.path);
      expect(await keyFile.readAsBytes(), first);
      expect(CoverUriSigner.sign('/a.jpg'), sig);
    });
  });
}
