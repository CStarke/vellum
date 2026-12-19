import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:vellum/core/db/vellum_database.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/backup/backup_file.dart';
import 'package:vellum/features/backup/backup_service.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';
import 'package:vellum/ui/widgets/backup_settings_card.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('vellum_backup_');
  });
  tearDown(() => tempDir.delete(recursive: true));

  /// A library rooted at [rootPath], standing in for one device.
  Future<(VellumDatabase, BackupService)> device(String rootPath) async {
    final name = rootPath.replaceAll(RegExp(r'\W'), '_');
    final db = await VellumDatabase.open(
      customPath: p.join(tempDir.path, '$name.db'),
    );
    addTearDown(db.close);
    await db.upsertLibraryRoot(
      LibraryRoot(id: rootPath, path: rootPath, label: 'Books'),
    );
    return (
      db,
      BackupService(
        db: db,
        coverCacheDirPath: p.join(tempDir.path, '${name}_covers'),
      ),
    );
  }

  /// IDs depend on the full path, as real ones do.
  Future<String> addBook(
    VellumDatabase db,
    String rootPath,
    String folder, {
    String? title,
    List<int> minutes = const [10, 20, 30],
    bool singleFile = false,
  }) async {
    final path = '$rootPath/$folder';
    final id = path.replaceAll(RegExp(r'\W'), '_');
    var start = 0;
    final chapters = <Chapter>[];
    for (var i = 0; i < minutes.length; i++) {
      final duration = minutes[i] * 60000;
      chapters.add(
        Chapter(
          id: '$id/ch$i',
          bookId: id,
          indexNum: i,
          title: 'Chapter ${i + 1}',
          filePath: singleFile ? '$path/book.m4b' : '$path/0${i + 1}.mp3',
          startOffsetMs: singleFile ? start : 0,
          durationMs: duration,
        ),
      );
      start += duration;
    }
    await db.upsertScannedBook(
      Book(
        id: id,
        rootId: rootPath,
        rawAlbum: title ?? folder,
        displayTitle: title ?? folder,
        folderPath: path,
        totalDurationMs: start,
        formatKind:
            singleFile ? AudiobookFormat.m4b : AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 1,
      ),
      chapters,
    );
    return id;
  }

  PlaybackStateRecord spot(
    String bookId,
    int chapter,
    int positionMs,
    int globalMs, {
    int playedAt = 1000,
    double speed = 1.0,
  }) =>
      PlaybackStateRecord(
        bookId: bookId,
        currentChapterId: '$bookId/ch$chapter',
        positionInChapterMs: positionMs,
        globalPositionMs: globalMs,
        lastPlayedAtMs: playedAt,
        playbackSpeed: speed,
      );

  Bookmark mark(String id, String bookId, {String note = 'note'}) => Bookmark(
        id: id,
        bookId: bookId,
        chapterId: '$bookId/ch1',
        positionInChapterMs: 5000,
        globalPositionMs: 605000,
        note: note,
        createdAtMs: 500,
      );

  /// Full trip through the file format.
  Future<BackupData> exportFrom(BackupService service) async =>
      BackupService.decode((await service.export()).bytes);

  test('moves everything to a device with different folder paths', () async {
    final (phone, phoneBackup) = await device('/storage/Audiobooks');
    final (pc, pcBackup) = await device('D:/Books');
    final from = await addBook(phone, '/storage/Audiobooks', 'Dune');
    final to = await addBook(pc, 'D:/Books', 'Dune');

    final cover = File(p.join(tempDir.path, 'mine.png'));
    await cover.writeAsBytes([1, 2, 3, 4]);
    await phone.savePlaybackState(spot(from, 1, 5000, 605000, speed: 1.5));
    await phone.insertBookmark(mark('bm', from, note: 'Spice “é” 🏜'));
    await phone.updateBookMetadata(
      bookId: from,
      displayTitle: 'Dune (mine)',
      author: 'Frank Herbert',
      narrator: null,
      seriesName: 'Dune',
      seriesIndex: '1',
      coverPath: cover.path,
      hasCustomMetadata: true,
    );
    await phone.saveSettings(
      const AppSettings(skipBackSeconds: 30, listenerName: 'Sam'),
    );

    final data = await exportFrom(phoneBackup);
    final plan = await pcBackup.restore(data, restoreSettings: true);
    expect(plan.matches, hasLength(1));

    final book = (await pc.getBookWithDetails(to))!;
    expect(book.playbackState!.currentChapterId, '$to/ch1');
    expect(book.playbackState!.globalPositionMs, 605000);
    expect(book.playbackState!.lastPlayedAtMs, 1000);
    expect(book.playbackState!.playbackSpeed, 1.5);
    expect(book.bookmarks.single.note, 'Spice “é” 🏜');
    expect(book.bookmarks.single.chapterId, '$to/ch1');
    expect(book.book.displayTitle, 'Dune (mine)');
    expect(book.book.author, 'Frank Herbert');
    expect(book.book.hasCustomMetadata, isTrue);
    expect(book.book.coverPath, isNot(cover.path));
    expect(await File(book.book.coverPath!).readAsBytes(), [1, 2, 3, 4]);
    final settings = await pc.getSettings();
    expect(settings.skipBackSeconds, 30);
    expect(settings.listenerName, 'Sam');
  });

  test('importing twice changes nothing the second time', () async {
    final (a, aBackup) = await device('/a');
    final (b, bBackup) = await device('/b');
    final from = await addBook(a, '/a', 'Dune');
    final to = await addBook(b, '/b', 'Dune');
    await a.savePlaybackState(spot(from, 1, 5000, 605000));
    await a.insertBookmark(mark('bm', from));

    final data = await exportFrom(aBackup);
    await bBackup.restore(data, restoreSettings: false);
    final again = await bBackup.restore(data, restoreSettings: false);
    expect(again.hasLibraryChanges, isFalse);
    expect(again.keptLocalProgress, 1);
    expect((await b.getBookWithDetails(to))!.bookmarks, hasLength(1));
  });

  test('keeps newer progress, local bookmarks, edits and settings', () async {
    final (a, aBackup) = await device('/a');
    final (b, bBackup) = await device('/b');
    final from = await addBook(a, '/a', 'Dune');
    final to = await addBook(b, '/b', 'Dune');
    Future<void> rename(VellumDatabase db, String id, String title) =>
        db.updateBookMetadata(
          bookId: id,
          displayTitle: title,
          author: null,
          narrator: null,
          seriesName: null,
          seriesIndex: null,
          coverPath: null,
          hasCustomMetadata: true,
        );

    // Further along, but listened to earlier.
    await a.savePlaybackState(spot(from, 2, 0, 1800000, playedAt: 1000));
    await a.insertBookmark(mark('from-a', from));
    await rename(a, from, 'From A');
    await a.saveSettings(const AppSettings(skipBackSeconds: 99));
    await b.savePlaybackState(spot(to, 0, 7000, 7000, playedAt: 2000));
    await b.insertBookmark(mark('from-b', to));
    await rename(b, to, 'From B');

    await bBackup.restore(await exportFrom(aBackup), restoreSettings: false);
    final book = (await b.getBookWithDetails(to))!;
    expect(book.playbackState!.globalPositionMs, 7000);
    expect({for (final m in book.bookmarks) m.id}, {'from-a', 'from-b'});
    expect(book.book.displayTitle, 'From B');
    expect((await b.getSettings()).skipBackSeconds, 15);
  });

  test('tells apart books with identical file names by length', () async {
    final (a, aBackup) = await device('/a');
    final (b, bBackup) = await device('/b');
    final one = await addBook(a, '/a', 'One', minutes: [10, 10]);
    await addBook(b, '/b', 'Uno', minutes: [10, 10]);
    await addBook(b, '/b', 'Dos', minutes: [50, 50]);
    await a.savePlaybackState(spot(one, 1, 0, 600000));

    final plan = await bBackup.plan(await exportFrom(aBackup));
    expect(plan.matches.single.$2.book.folderPath, '/b/Uno');
  });

  test('skips and lists unclear and missing books', () async {
    final (a, aBackup) = await device('/a');
    final (b, bBackup) = await device('/b');
    final twin = await addBook(a, '/a', 'Twin');
    final gone = await addBook(a, '/a', 'Gone', minutes: [1, 2]);
    await addBook(b, '/b', 'copy1', title: 'Twin');
    await addBook(b, '/b', 'copy2', title: 'Twin');
    await a.savePlaybackState(spot(twin, 1, 0, 600000));
    await a.savePlaybackState(spot(gone, 1, 0, 60000));

    final plan =
        await bBackup.restore(await exportFrom(aBackup), restoreSettings: false);
    expect(plan.unclear, ['Twin']);
    expect(plan.notFound, ['Gone']);
    for (final book in await b.getAllBooksWithDetails()) {
      expect(book.playbackState, isNull);
    }
  });

  test('two backup books never share one local book', () async {
    final (a, aBackup) = await device('/a');
    final (b, bBackup) = await device('/b');
    for (final folder in ['copy1', 'copy2']) {
      final id = await addBook(a, '/a', folder, title: 'Twin');
      await a.savePlaybackState(spot(id, 1, 0, 600000));
    }
    await addBook(b, '/b', 'other', title: 'Twin');
    final plan = await bBackup.plan(await exportFrom(aBackup));
    expect(plan.matches, isEmpty);
    expect(plan.unclear, ['Twin', 'Twin']);
  });

  test('maps position across editions split differently', () async {
    final (a, aBackup) = await device('/a');
    final (b, bBackup) = await device('/b');
    final from = await addBook(a, '/a', 'Dune');
    final to = await addBook(
      b,
      '/b',
      'Dune',
      minutes: [30, 30],
      singleFile: true,
    );
    // 35 minutes in: third chapter there, second chapter here.
    await a.savePlaybackState(spot(from, 2, 300000, 2100000));
    await bBackup.restore(await exportFrom(aBackup), restoreSettings: false);
    final state = (await b.getBookWithDetails(to))!.playbackState!;
    expect(state.currentChapterId, '$to/ch1');
    expect(state.positionInChapterMs, 300000);
    expect(state.globalPositionMs, 2100000);
  });

  test('a failed restore changes nothing', () async {
    final (db, _) = await device('/a');
    final id = await addBook(db, '/a', 'Dune');
    await expectLater(
      db.applyRestore(
        states: [spot(id, 1, 0, 600000)],
        bookmarks: [mark('bad', 'no-such-book')],
        metadata: const [],
        settings: const AppSettings(skipBackSeconds: 99),
      ),
      throwsA(anything),
    );
    expect((await db.getBookWithDetails(id))!.playbackState, isNull);
    expect((await db.getSettings()).skipBackSeconds, 15);
  });

  group('refuses', () {
    Matcher refused(String text) => throwsA(
          isA<BackupException>()
              .having((e) => e.message, 'message', contains(text)),
        );
    Uint8List zip(Object? json) => ZipEncoder().encodeBytes(
          Archive()
            ..addFile(ArchiveFile.string('backup.json', jsonEncode(json))),
        );

    test('random, empty, truncated and corrupted files', () async {
      final (db, service) = await device('/a');
      final id = await addBook(db, '/a', 'Dune');
      await db.savePlaybackState(spot(id, 1, 0, 600000));
      final good = (await service.export()).bytes;
      final flipped = Uint8List.fromList(good)..[good.length ~/ 3] ^= 0xFF;
      for (final bytes in [
        Uint8List(0),
        Uint8List.fromList(utf8.encode('not a backup')),
        Uint8List.sublistView(good, 0, good.length ~/ 2),
        flipped,
      ]) {
        await expectLater(BackupService.decode(bytes), refused('damaged'));
      }
    });

    test('other zips and wrongly typed contents', () {
      expect(() => BackupCodec.decode(zip({'a': 1})), refused('damaged'));
      expect(
        () => BackupCodec.decode(zip({
              'format': 'vellum-backup',
              'version': 1,
              'exported_at_ms': 1,
              'settings': {'skip_back_seconds': 'lots'},
              'books': [],
            })),
        refused('damaged'),
      );
    });

    test('backups from a newer Vellum', () {
      expect(
        () => BackupCodec.decode(
          zip({'format': 'vellum-backup', 'version': 99}),
        ),
        refused('newer version'),
      );
    });
  });

  testWidgets('export and import buttons sit side by side on a narrow phone', (
    tester,
  ) async {
    // The default test font is far wider than the real one.
    await tester.runAsync(() async {
      final bytes = await File('fonts/Zilla_Slab/ZillaSlab-Bold.ttf').readAsBytes();
      await (FontLoader('ZillaSlab')
            ..addFont(Future.value(ByteData.sublistView(bytes))))
          .load();
    });
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(28),
              child: BackupSettingsButtons(),
            ),
          ),
        ),
      ),
    );
    final export = tester.getRect(find.text('Export data'));
    final import = tester.getRect(find.text('Import data'));
    expect(export.top, import.top);
    expect(export.height, import.height);
    expect(export.height, lessThan(30), reason: 'label should not wrap');
    expect(export.right, lessThan(import.left));
  });

  testWidgets('preview lists problems and only enables useful imports', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<bool>(
              context: context,
              builder: (_) => const RestorePreviewDialog(
                data: BackupData(exportedAtMs: 0, settings: {}, books: []),
                plan: RestorePlan(
                  matches: [],
                  notFound: ['Gone'],
                  unclear: ['Twin'],
                  states: [],
                  bookmarks: [],
                  edits: [],
                  keptLocalProgress: 0,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Not found (1)'), findsOneWidget);
    expect(find.text('• Twin'), findsOneWidget);

    FilledButton button() => tester.widget(find.byType(FilledButton));
    expect(button().onPressed, isNull);
    await tester.tap(find.text('Also restore settings'));
    await tester.pump();
    expect(button().onPressed, isNotNull);
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
