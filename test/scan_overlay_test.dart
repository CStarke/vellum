import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/library/library_scanner.dart';
import 'package:vellum/features/library/metadata_parser.dart';
import 'package:vellum/state/vellum_providers.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';
import 'package:vellum/ui/widgets/scan_overlay.dart';
import 'package:vellum/ui/widgets/scan_shelf.dart';

void main() {
  var dismissed = 0;
  var retried = 0;
  var opened = 0;

  Future<void> show(WidgetTester tester, ScanStatus status) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVellumTheme('amber'),
        home: Scaffold(
          body: ScanOverlay(
            status: status,
            onDismissError: () => dismissed++,
            onRetry: () => retried++,
            onOpenSettings: () => opened++,
          ),
        ),
      ),
    );
  }

  Future<void> wait(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  ScanStatus scanning(List<String> books) => ScanStatus(
        isScanning: true,
        booksFound: books.length,
        expectedBooks: 4,
        folder: 'Audiobooks',
        recentBooks: books,
      );

  testWidgets('shows the current book, then the result, then goes away', (
    tester,
  ) async {
    await show(tester, const ScanStatus());
    await show(tester, scanning([]));
    await wait(tester, 400);
    expect(find.text('Browsing Audiobooks…'), findsOneWidget);

    await show(tester, scanning(['Dune', 'The Two Towers']));
    await wait(tester, 600);
    expect(find.text('The Two Towers'), findsOneWidget);
    expect(find.textContaining('·  2'), findsOneWidget);

    await show(
      tester,
      const ScanStatus(
        booksFound: 2,
        recentBooks: ['Dune', 'The Two Towers'],
        result: ScanResult(added: 2, removed: 0, total: 2),
      ),
    );
    await wait(tester, 900);
    expect(find.text('2 new books on the shelf'), findsOneWidget);
    expect(find.text('2 BOOKS IN ALL'), findsOneWidget);
    await wait(tester, 4000);
    expect(find.textContaining('on the shelf'), findsNothing);
    // Nothing keeps animating once it is gone.
    await tester.pumpAndSettle();
  });

  testWidgets('an instant scan still sets its books down one by one', (
    tester,
  ) async {
    final titles = [for (var i = 33; i <= 40; i++) 'Book $i'];
    await show(tester, const ScanStatus());
    await show(tester, scanning([]));
    await show(
      tester,
      ScanStatus(
        booksFound: 40,
        recentBooks: titles,
        result: const ScanResult(added: 0, removed: 0, total: 40),
      ),
    );
    final falls = <int>{};
    final counts = <int>[];
    for (var ms = 0; ms < 2100; ms += 50) {
      final shelf = tester.widget<ScanShelf>(find.byType(ScanShelf));
      falls.add(shelf.books);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        final match = RegExp(r'·  (\d+)').firstMatch(text.data ?? '');
        if (match != null) counts.add(int.parse(match[1]!));
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(falls, containsAll([1, 2, 3, 4, 5, 6, 7]));
    expect(falls, hasLength(lessThanOrEqualTo(8)));
    expect(counts, orderedEquals([...counts]..sort()));
    expect(counts.last, 40);
    // Caught up and done within about two seconds.
    expect(find.text("Everything's in its place"), findsOneWidget);
    await wait(tester, 4000);
  });

  testWidgets('a problem stays until dismissed and offers a way forward', (
    tester,
  ) async {
    await show(
      tester,
      const ScanStatus(error: 'Broken', errorAction: ScanErrorAction.retry),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Broken'), findsOneWidget);
    expect(find.text('Open settings'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.tap(find.text('Dismiss'));
    expect((retried, dismissed), (1, 1));

    await show(
      tester,
      const ScanStatus(
        error: 'Denied',
        errorAction: ScanErrorAction.openSettings,
      ),
    );
    await tester.pump();
    expect(find.text('Try again'), findsNothing);
    await tester.tap(find.text('Open settings'));
    expect(opened, 1);
  });

  testWidgets('holds still when animations are turned off', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await show(tester, scanning(['Dune']));
    await wait(tester, 1000);
    expect(find.text('Dune'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  group('library controller', () {
    late Directory temp;
    late VellumDatabase db;
    late ProviderContainer container;
    final seen = <ScanStatus>[];

    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vellum_scan_');
      db = await VellumDatabase.open(
        customPath: p.join(temp.path, 'test.db'),
      );
      seen.clear();
      container = ProviderContainer(
        overrides: [
          vellumDatabaseProvider.overrideWithValue(db),
          coverCacheDirProvider.overrideWithValue(p.join(temp.path, 'covers')),
        ],
      );
      container.listen(scanStatusProvider, (_, s) => seen.add(s));
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      await temp.delete(recursive: true);
    });

    Future<LibraryRoot> addRoot(String name, List<String> books) async {
      for (final book in books) {
        final dir = Directory(p.join(temp.path, name, book));
        await dir.create(recursive: true);
        await File(p.join(dir.path, '01.mp3')).writeAsBytes([1, 2, 3]);
      }
      final root = LibraryRoot(
        id: name,
        path: p.join(temp.path, name),
        label: name,
      );
      await db.upsertLibraryRoot(root);
      return root;
    }

    test('several folders give one result with what changed', () async {
      await addRoot('one', ['A', 'B']);
      await addRoot('two', ['C']);
      final controller = container.read(libraryControllerProvider);
      await controller.rescanAll();

      expect(seen.where((s) => !s.isScanning), hasLength(1));
      final first = seen.last.result!;
      expect((first.added, first.removed, first.total), (3, 0, 3));
      expect(seen.first.expectedBooks, isNull);
      expect(seen[seen.length - 2].booksFound, 3);

      await Directory(p.join(temp.path, 'one', 'B')).delete(recursive: true);
      seen.clear();
      await controller.rescanAll();
      final second = seen.last.result!;
      expect((second.added, second.removed, second.total), (0, 1, 2));
      expect(seen.first.expectedBooks, 3);
    });

    test('loose files announce each book as soon as it is met', () async {
      final dir = Directory(p.join(temp.path, 'loose'));
      await dir.create();
      for (final name in ['a1', 'a2', 'b1', 'b2']) {
        await File(p.join(dir.path, '$name.mp3')).writeAsBytes([1, 2, 3]);
      }
      final root = LibraryRoot(id: 'loose', path: dir.path, label: 'loose');
      await db.upsertLibraryRoot(root);

      var read = 0;
      final albumsRead = <String>{};
      final counts = <int>[];
      final scanner = LibraryScanner(
        db: db,
        coverCacheDirPath: p.join(temp.path, 'covers'),
        readMetadata: (path) async {
          read++;
          final album = p.basename(path).startsWith('a') ? 'Alpha' : 'Beta';
          albumsRead.add(album);
          return ExtractedAudioMetadata(album: album, durationMs: 1000);
        },
      );
      final total = await scanner.scanRoot(
        root,
        cleanAlbumPrefixes: true,
        onProgress: (prog) {
          if (counts.isEmpty) expect(read, 1);
          if (read < 4) expect(prog.booksFound, albumsRead.length);
          counts.add(prog.booksFound);
        },
      );
      expect(total, 2);
      expect(counts, [1, 2, 2, 2]);
    });

    test('a missing folder is reported but the others still scan', () async {
      final gone = await addRoot('gone', []);
      await addRoot('here', ['A']);
      await container.read(libraryControllerProvider).rescanAll();
      final last = container.read(scanStatusProvider);
      expect(last.isScanning, isFalse);
      expect(last.error, startsWith('${gone.label}: Scan failed'));
      expect(last.errorAction, ScanErrorAction.retry);
      expect(await db.getBookScanIndexForRoot('here'), hasLength(1));

      container.read(libraryControllerProvider).dismissScanError();
      expect(container.read(scanStatusProvider).error, isNull);
    });
  });
}
