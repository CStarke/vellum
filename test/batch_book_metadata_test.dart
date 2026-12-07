import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/state/vellum_providers.dart';

void main() {
  group('VellumDatabase batch book metadata', () {
    late VellumDatabase db;

    setUp(() async {
      db = await VellumDatabase.openInMemory();
      await db.upsertLibraryRoot(
        const LibraryRoot(id: 'r1', path: '/tmp/books', label: 'Books'),
      );

      for (var i = 1; i <= 3; i++) {
        await db.upsertScannedBook(
          Book(
            id: 'b$i',
            rootId: 'r1',
            rawAlbum: 'Raw $i',
            displayTitle: 'Book Title $i',
            author: i == 1 ? 'Original Author' : 'Other Author',
            narrator: 'Shared Narrator',
            seriesName: null,
            seriesIndex: i == 3 ? '99' : null,
            folderPath: '/tmp/books/$i',
            coverPath: '/tmp/books/$i/cover.jpg',
            totalDurationMs: 60000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: 'hash-$i',
            addedAtMs: i,
          ),
          [
            Chapter(
              id: 'c$i',
              bookId: 'b$i',
              indexNum: 0,
              title: 'Chapter 1',
              filePath: '/tmp/books/$i/01.mp3',
              startOffsetMs: 0,
              durationMs: 60000,
            ),
          ],
        );
      }
    });

    tearDown(() async {
      await db.close();
    });

    test('updates only toggled fields and preserves untouched values', () async {
      await db.updateBooksMetadataBatch(
        bookIds: const ['b1', 'b2'],
        patch: const BookMetadataBatchPatch(
          updateAuthor: true,
          author: 'Brandon Sanderson',
          updateSeriesName: true,
          seriesName: 'Mistborn',
        ),
      );

      final b1 = (await db.getBookWithDetails('b1'))!.book;
      final b2 = (await db.getBookWithDetails('b2'))!.book;
      final b3 = (await db.getBookWithDetails('b3'))!.book;

      expect(b1.displayTitle, 'Book Title 1');
      expect(b1.author, 'Brandon Sanderson');
      expect(b1.narrator, 'Shared Narrator');
      expect(b1.seriesName, 'Mistborn');
      expect(b1.coverPath, '/tmp/books/1/cover.jpg');
      expect(b1.hasCustomMetadata, isTrue);

      expect(b2.displayTitle, 'Book Title 2');
      expect(b2.author, 'Brandon Sanderson');
      expect(b2.narrator, 'Shared Narrator');
      expect(b2.seriesName, 'Mistborn');
      expect(b2.coverPath, '/tmp/books/2/cover.jpg');
      expect(b2.hasCustomMetadata, isTrue);

      // Unselected book stays untouched.
      expect(b3.author, 'Other Author');
      expect(b3.seriesName, isNull);
      expect(b3.seriesIndex, '99');
      expect(b3.hasCustomMetadata, isFalse);
    });

    test('clears toggled blank fields and assigns sequential series indices',
        () async {
      await db.updateBooksMetadataBatch(
        bookIds: const ['b3', 'b1'],
        patch: const BookMetadataBatchPatch(
          updateNarrator: true,
          narrator: null,
          seriesIndicesByBookId: {'b3': '4', 'b1': '5'},
        ),
      );

      final b3 = (await db.getBookWithDetails('b3'))!.book;
      final b1 = (await db.getBookWithDetails('b1'))!.book;

      expect(b3.narrator, isNull);
      expect(b3.seriesIndex, '4');
      expect(b1.narrator, isNull);
      expect(b1.seriesIndex, '5');
    });

    test('resetBooksMetadataFlags clears custom flags without wiping content hashes',
        () async {
      await db.updateBooksMetadataBatch(
        bookIds: const ['b1', 'b2'],
        patch: const BookMetadataBatchPatch(
          updateAuthor: true,
          author: 'Custom Author',
        ),
      );

      await db.resetBooksMetadataFlags(const ['b1', 'b2']);

      final b1 = (await db.getBookWithDetails('b1'))!.book;
      final b2 = (await db.getBookWithDetails('b2'))!.book;
      final b3 = (await db.getBookWithDetails('b3'))!.book;

      expect(b1.hasCustomMetadata, isFalse);
      expect(b1.contentHash, 'hash-1');
      expect(b2.hasCustomMetadata, isFalse);
      expect(b2.contentHash, 'hash-2');
      expect(b3.contentHash, 'hash-3');
    });

    test('database writes propagate automatically to providers', () async {
      final container = ProviderContainer(
        overrides: [vellumDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);

      container.listen(booksProvider, (_, _) {});
      container.listen(settingsProvider, (_, _) {});
      container.listen(libraryRootsProvider, (_, _) {});

      final initialBooks = await container.read(booksProvider.future);
      expect(initialBooks.length, 3);
      final initialSettings = await container.read(settingsProvider.future);
      expect(initialSettings.accentPreset, 'amber');
      final initialRoots = await container.read(libraryRootsProvider.future);
      expect(initialRoots.map((r) => r.id), ['r1']);

      // Direct DB mutations update providers without manual refresh calls.
      await db.updateBookMetadata(
        bookId: 'b1',
        displayTitle: 'Updated Title',
        author: 'Updated Author',
        narrator: 'Shared Narrator',
        seriesName: null,
        seriesIndex: null,
        coverPath: '/tmp/books/1/cover.jpg',
        hasCustomMetadata: true,
      );
      await db.savePlaybackState(
        const PlaybackStateRecord(
          bookId: 'b1',
          currentChapterId: 'c1',
          positionInChapterMs: 12000,
          globalPositionMs: 12000,
          lastPlayedAtMs: 999,
        ),
      );
      await db.saveSettings(
        initialSettings.copyWith(accentPreset: 'sage', skipBackSeconds: 30),
      );
      await db.upsertLibraryRoot(
        const LibraryRoot(id: 'r2', path: '/tmp/books2', label: 'Books 2'),
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));

      final updatedB1 = container
          .read(booksProvider)
          .value!
          .firstWhere((b) => b.book.id == 'b1');
      expect(updatedB1.book.displayTitle, 'Updated Title');
      expect(updatedB1.book.author, 'Updated Author');
      expect(updatedB1.playbackState?.globalPositionMs, 12000);

      final updatedSettings = container.read(settingsProvider).value!;
      expect(updatedSettings.accentPreset, 'sage');
      expect(updatedSettings.skipBackSeconds, 30);

      final updatedRoots = container.read(libraryRootsProvider).value!;
      expect(updatedRoots.map((r) => r.id), containsAll(['r1', 'r2']));
    });
  });
}
