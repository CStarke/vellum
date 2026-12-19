import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/library/library_scanner.dart';
import 'package:vellum/features/library/metadata_parser.dart';

/// One folder of loose files from several books, where the first letter of a
/// file's name says which book it belongs to.
void main() {
  late Directory temp;
  late VellumDatabase db;
  late LibraryRoot root;
  late LibraryScanner scanner;
  final read = <String>[];

  File file(String name) => File(p.join(temp.path, 'books', name));

  Future<int> scan({bool clean = true, bool force = false}) {
    read.clear();
    return scanner.scanRoot(
      root,
      cleanAlbumPrefixes: clean,
      forceFullRescan: force,
    );
  }

  Future<Map<String, int>> chapterCounts() async => {
        for (final b in await db.getAllBooksWithDetails())
          b.book.displayTitle: b.chapters.length,
      };

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vellum_loose_');
    db = await VellumDatabase.openInMemory();
    root = LibraryRoot(
      id: 'r',
      path: p.join(temp.path, 'books'),
      label: 'Books',
    );
    await Directory(root.path).create();
    await db.upsertLibraryRoot(root);
    for (final name in ['a1.mp3', 'a2.mp3', 'b1.mp3', 'b2.mp3', 'm.m4b']) {
      await file(name).writeAsBytes([1, 2, 3]);
    }
    scanner = LibraryScanner(
      db: db,
      coverCacheDirPath: p.join(temp.path, 'covers'),
      readMetadata: (path) async {
        final name = p.basename(path);
        read.add(name);
        return ExtractedAudioMetadata(
          album: switch (name[0]) { 'a' => 'Alpha', 'b' => 'Beta', _ => 'Mono' },
          durationMs: 1000,
        );
      },
    );
    expect(await scan(), 3);
    expect(read, hasLength(5));
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  test('an unchanged folder is not read again', () async {
    expect(await scan(), 3);
    expect(read, isEmpty);
    expect(await chapterCounts(), {'Alpha': 2, 'Beta': 2, 'Mono': 1});
  });

  test('a changed .m4b does not cause the loose files to be read', () async {
    await file('m.m4b').writeAsBytes([1, 2, 3, 4]);
    expect(await scan(), 3);
    expect(read, ['m.m4b']);
  });

  test('a file added to an existing book joins it', () async {
    await file('a3.mp3').writeAsBytes([1]);
    expect(await scan(), 3);
    expect(await chapterCounts(), {'Alpha': 3, 'Beta': 2, 'Mono': 1});
    await scan();
    expect(read, isEmpty);
  });

  test('a changed or removed file is noticed', () async {
    await file('b1.mp3').writeAsBytes([9, 9, 9, 9]);
    await scan();
    expect(read, contains('b1.mp3'));

    await file('b2.mp3').delete();
    await scan();
    expect(await chapterCounts(), {'Alpha': 2, 'Beta': 1, 'Mono': 1});
  });

  test('removing a whole book leaves the others alone', () async {
    final alpha = (await db.getAllBooksWithDetails())
        .singleWhere((b) => b.book.displayTitle == 'Alpha');
    await file('b1.mp3').delete();
    await file('b2.mp3').delete();
    expect(await scan(), 2);
    expect(read, isEmpty);
    final left = await db.getAllBooksWithDetails();
    expect([for (final b in left) b.book.id], contains(alpha.book.id));
    expect(await chapterCounts(), {'Alpha': 2, 'Mono': 1});
  });

  test('new artwork, title cleaning and full rescans still re-read', () async {
    await file('cover.jpg').writeAsBytes([1]);
    await scan();
    expect(read, hasLength(5));
    await scan(clean: false);
    expect(read, hasLength(5));
    await scan(clean: false, force: true);
    expect(read, hasLength(5));
  });
}
