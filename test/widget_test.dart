import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/player/sleep_timer.dart';
import 'package:vellum/features/player/vellum_audio_handler.dart';
import 'package:vellum/state/vellum_providers.dart';
import 'package:vellum/ui/screens/book_detail_screen.dart';
import 'package:vellum/ui/screens/library_screen.dart';
import 'package:vellum/ui/screens/now_playing_screen.dart';
import 'package:vellum/ui/screens/settings_screen.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';
import 'package:vellum/ui/widgets/book_cover.dart';
import 'package:vellum/ui/widgets/collection_folders.dart';
import 'package:vellum/ui/widgets/folder_flight_overlay.dart';
import 'package:vellum/ui/widgets/library_book_tiles.dart';
import 'package:vellum/ui/widgets/mini_player_bar.dart';
import 'package:vellum/ui/widgets/play_pause_button.dart';
import 'package:vellum/ui/widgets/playback_speed_sheet.dart';
import 'package:vellum/ui/widgets/skip_arrow_icon.dart';
import 'package:vellum/ui/widgets/sleep_timer_sheet.dart';

class _FakeAudioHandler extends Fake implements VellumAudioHandler {
  final List<int> skippedSeconds = [];
  final List<double> speedCalls = [];
  int prevCount = 0;
  int nextCount = 0;
  int playCount = 0;
  int pauseCount = 0;

  late final SleepTimerController _sleepTimer = SleepTimerController(
    onExpire: pause,
  );

  @override
  SleepTimerState get currentSleepTimer => _sleepTimer.currentState;

  @override
  Stream<SleepTimerState> get sleepTimerStream => _sleepTimer.stream;

  @override
  void setSleepTimer(Duration duration) => _sleepTimer.startCountdown(duration);

  @override
  void extendSleepTimer(Duration delta) => _sleepTimer.extend(delta);

  @override
  void setSleepTimerEndOfChapter() => _sleepTimer.startEndOfChapter(
        bookId: 'b1',
        chapterIndex: 0,
      );

  @override
  void cancelSleepTimer() => _sleepTimer.cancel();

  Future<void> disposeSleepTimer() => _sleepTimer.dispose();

  @override
  Future<void> play() async {
    playCount++;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
  }

  @override
  Future<void> skipBy(int deltaSeconds) async {
    skippedSeconds.add(deltaSeconds);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    speedCalls.add(speed);
  }

  @override
  Future<void> jumpToPreviousChapter() async {
    prevCount++;
  }

  @override
  Future<void> jumpToNextChapter() async {
    nextCount++;
  }

  @override
  Future<void> setListeningPartyActive(bool active) async {}

  @override
  Future<void> setPartyPausedIdleSleep(bool sleep) async {}
}

class _TestSettingsNotifier extends SettingsNotifier {
  _TestSettingsNotifier([this.initial = const AppSettings()]);

  final AppSettings initial;

  @override
  Future<AppSettings> build() async => initial;

  @override
  Future<void> updateSettings(AppSettings updated) async {
    state = AsyncData(updated);
  }
}

class _TestLibraryRootsNotifier extends LibraryRootsNotifier {
  @override
  Future<List<LibraryRoot>> build() async => const [];
}

class _TestBooksNotifier extends BooksNotifier {
  _TestBooksNotifier([this.initialBooks = const []]);

  final List<BookWithDetails> initialBooks;

  @override
  Future<List<BookWithDetails>> build() async => initialBooks;
}

class _FakeLibraryController extends Fake implements LibraryController {
  List<Book>? lastUpdatedBooks;
  bool lastUpdateAuthor = false;
  String? lastAuthor;
  bool lastUpdateNarrator = false;
  bool lastUpdateSeriesName = false;
  String? lastSeriesName;
  Map<String, String>? lastSeriesIndices;

  @override
  Future<String?> pickCoverImage() async => null;

  @override
  Future<void> updateMultipleBooksMetadata({
    required List<Book> books,
    bool updateAuthor = false,
    String? author,
    bool updateNarrator = false,
    String? narrator,
    bool updateSeriesName = false,
    String? seriesName,
    bool updateCover = false,
    String? coverPath,
    Map<String, String>? seriesIndicesByBookId,
  }) async {
    lastUpdatedBooks = books;
    lastUpdateAuthor = updateAuthor;
    lastAuthor = author;
    lastUpdateNarrator = updateNarrator;
    lastUpdateSeriesName = updateSeriesName;
    lastSeriesName = seriesName;
    lastSeriesIndices = seriesIndicesByBookId;
  }
}

void main() {
  testWidgets('Vellum LibraryScreen renders empty shelf state cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(_TestBooksNotifier.new),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Vellum'), findsOneWidget);
    expect(find.text('Your shelf is waiting'), findsOneWidget);
    expect(find.text('Choose Audiobook Folder'), findsOneWidget);
  });

  testWidgets('SettingsScreen edits skip intervals and selects accent circles', (
    tester,
  ) async {
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
        ],
        child: Builder(
          builder: (context) {
            container = ProviderScope.containerOf(context);
            return MaterialApp(
              theme: buildVellumTheme('amber'),
              home: const SettingsScreen(),
            );
          },
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('ACCENT COLOR'), findsOneWidget);
    expect(find.text('WARM ACCENT'), findsNothing);
    expect(find.text('Burnished Amber'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(
      VellumPalette.accents.keys,
      ['amber', 'clay', 'sage', 'teal', 'slate', 'plum'],
    );

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    final backRect = tester.getRect(fields.at(0));
    final forwardRect = tester.getRect(fields.at(1));
    expect(backRect.top, equals(forwardRect.top));
    expect(backRect.left, lessThan(forwardRect.left));

    await tester.enterText(fields.at(0), '20');
    await tester.enterText(fields.at(1), '45');
    await tester.pump();

    expect(container.read(settingsProvider).value?.skipBackSeconds, 20);
    expect(container.read(settingsProvider).value?.skipForwardSeconds, 45);

    await tester.tap(find.bySemanticsLabel('clay'));
    await tester.pump();
    expect(container.read(settingsProvider).value?.accentPreset, 'clay');

    await tester.tap(find.bySemanticsLabel('plum'));
    await tester.pump();
    expect(container.read(settingsProvider).value?.accentPreset, 'plum');

    expect(find.text('PLANNED IN ROADMAP.MD'), findsNothing);
    expect(find.textContaining('HP01: Title'), findsNothing);
  });

  testWidgets('MiniPlayerBar shows trimmed chapter marker like Ch 24 • Occlumency', (
    tester,
  ) async {
    final chapters = List<Chapter>.generate(
      38,
      (i) => Chapter(
        id: 'ch-$i',
        bookId: 'b1',
        indexNum: i,
        title: i == 23 ? 'Chapter 24: Occlumency' : 'Chapter ${i + 1}',
        filePath: '/tmp/ch$i.mp3',
        startOffsetMs: 0,
        durationMs: 60000,
      ),
    );
    final bookDetails = BookWithDetails(
      book: const Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'HP05: Harry Potter and the Order of the Phoenix',
        displayTitle: 'Harry Potter and the Order of the Phoenix',
        folderPath: '/tmp',
        totalDurationMs: 38 * 60000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: chapters,
      bookmarks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              ActivePlaybackSnapshot(
                book: bookDetails,
                currentChapterIndex: 23,
                positionInChapterMs: 15000,
                globalPositionMs: 23 * 60000 + 15000,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const Scaffold(bottomNavigationBar: MiniPlayerBar()),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Ch 24 • Occlumency'), findsOneWidget);
    expect(find.byType(SkipArrowButton), findsOneWidget);
    await tester.tap(find.byTooltip('Back 15s'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final miniTransforms = tester.widgetList<Transform>(
      find.descendant(
        of: find.byTooltip('Back 15s'),
        matching: find.byType(Transform),
      ),
    );
    // Outer Transform scales (>1.0 mid-pulse) and inner Transform rotates arrow.
    expect(
      miniTransforms.any((t) => t.transform.storage[0] > 1.0),
      isTrue,
    );
    expect(
      miniTransforms.any((t) => t.transform.storage[0] < 1.0),
      isTrue,
    );
    await tester.pumpAndSettle();
  });

  testWidgets(
      'NowPlayingScreen syncs elapsed/remaining times and moves Add Bookmark to app bar',
      (tester) async {
    const ch = Chapter(
      id: 'ch-0',
      bookId: 'b1',
      indexNum: 0,
      title: 'Chapter 01: The Boy Who Lived',
      filePath: '/tmp/ch1.mp3',
      startOffsetMs: 0,
      durationMs: 123456, // rounds to 123s = 02:03
    );
    final bookDetails = BookWithDetails(
      book: const Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'HP01: Harry Potter',
        displayTitle: 'Harry Potter',
        folderPath: '/tmp',
        totalDurationMs: 123456,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: const [ch],
      bookmarks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              ActivePlaybackSnapshot(
                book: bookDetails,
                currentChapterIndex: 0,
                positionInChapterMs: 900, // 0s elapsed -> 00:00 and -02:03
                globalPositionMs: 900,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const NowPlayingScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('NOW LISTENING'), findsOneWidget);
    expect(find.text('Multi-file Chapters'), findsNothing);
    expect(find.text('Add Bookmark'), findsNothing);
    expect(find.text('Chapters'), findsNothing);
    expect(find.byIcon(Icons.bookmark_add_outlined), findsOneWidget);
    expect(find.byIcon(Icons.format_list_numbered_rounded), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('-02:03'), findsOneWidget);
    for (final label in const ['00:00', '-02:03']) {
      final ink = tester.widget<InkWell>(
        find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
      );
      expect(ink.splashFactory, NoSplash.splashFactory);
      expect(
        ink.overlayColor?.resolve({WidgetState.pressed}),
        Colors.transparent,
      );
    }
    expect(find.text('Book 1%'), findsNothing);
    expect(find.text('3m left'), findsNothing);

    await tester.tap(find.text('00:00'));
    await tester.pump();

    expect(find.text('Book 1%'), findsOneWidget);
    expect(find.text('3m left'), findsOneWidget);
    expect(find.text('00:00'), findsNothing);

    await tester.tap(find.text('3m left'));
    await tester.pump();

    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('-02:03'), findsOneWidget);

    final prevRect = tester.getRect(find.byTooltip('Previous chapter'));
    final backRect = tester.getRect(find.byTooltip('Back 15s'));
    final playRect = tester.getRect(find.byType(PlayPauseButton));
    final fwdRect = tester.getRect(find.byTooltip('Forward 15s'));
    final nextRect = tester.getRect(find.byTooltip('Next chapter'));

    final gap1 = backRect.left - prevRect.right;
    final gap2 = playRect.left - backRect.right;
    final gap3 = fwdRect.left - playRect.right;
    final gap4 = nextRect.left - fwdRect.right;
    expect(gap1, closeTo(gap2, 1.0));
    expect(gap2, closeTo(gap3, 1.0));
    expect(gap3, closeTo(gap4, 1.0));
  });

  testWidgets('BookDetailScreen opens Edit Book Info dialog', (tester) async {
    final details = BookWithDetails(
      book: const Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        author: 'Test Author',
        narrator: 'Test Narrator',
        folderPath: '/tmp',
        totalDurationMs: 60000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: const [
        Chapter(
          id: 'c1',
          bookId: 'b1',
          indexNum: 0,
          title: 'Chapter 01: Beginning',
          filePath: '/tmp/01.mp3',
          startOffsetMs: 0,
          durationMs: 60000,
        ),
      ],
      bookmarks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier([details])),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const BookDetailScreen(bookId: 'b1'),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Multi-file Chapters'), findsNothing);
    expect(find.text('Chapters • 1'), findsOneWidget);
    expect(find.text('Bookmarks • 0'), findsOneWidget);
    final tabHeaderContainer = tester.widget<Container>(
      find.ancestor(
        of: find.byType(TabBar),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  const BorderRadius.vertical(bottom: Radius.circular(22)),
        ),
      ),
    );
    expect(
      (tabHeaderContainer.decoration as BoxDecoration).color,
      isNot(VellumPalette.bg),
    );
    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabBar.dividerHeight, 0);
    expect(tabBar.splashFactory, NoSplash.splashFactory);
    expect(
      tabBar.overlayColor?.resolve({WidgetState.pressed}),
      Colors.transparent,
    );

    await tester.tap(find.text('Bookmarks • 0'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"+ Bookmark"'), findsNothing);
    expect(find.byIcon(Icons.bookmark_add_outlined), findsOneWidget);

    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();

    expect(find.text('Edit Book Info'), findsOneWidget);
    expect(find.text('Add cover'), findsOneWidget);
    expect(find.text('Reset to file tags'), findsNothing);
    expect(find.text('Reset'), findsOneWidget);
    final resetRect = tester.getRect(find.text('Reset'));
    final cancelRect = tester.getRect(find.text('Cancel'));
    final saveRect = tester.getRect(find.text('Save'));
    expect(resetRect.left, lessThan(cancelRect.left));
    expect(cancelRect.left, lessThan(saveRect.left));
    expect((resetRect.center.dy - cancelRect.center.dy).abs(), lessThan(4.0));
  });

  testWidgets(
      'LibraryScreen omits Continue Listening card and keeps bottom bar paused on last book',
      (tester) async {
    final details = BookWithDetails(
      book: const Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 120000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: const [
        Chapter(
          id: 'c1',
          bookId: 'b1',
          indexNum: 0,
          title: 'Chapter 01: Opening',
          filePath: '/tmp/01.mp3',
          startOffsetMs: 0,
          durationMs: 120000,
        ),
      ],
      playbackState: const PlaybackStateRecord(
        bookId: 'b1',
        currentChapterId: 'c1',
        positionInChapterMs: 30000,
        globalPositionMs: 30000,
        lastPlayedAtMs: 1000,
      ),
      bookmarks: const [],
    );

    final handler = _FakeAudioHandler();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier([details])),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              ActivePlaybackSnapshot(
                book: details,
                currentChapterIndex: 0,
                positionInChapterMs: 30000,
                globalPositionMs: 30000,
                isPlaying: false,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('CONTINUE LISTENING'), findsNothing);
    expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
    expect(find.byTooltip('Grid view'), findsOneWidget);
    expect(find.text('Ch 1 • Opening'), findsOneWidget);
    expect(find.byType(PlayPauseButton), findsOneWidget);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    final miniSkipBtn = tester.widget<IconButton>(
      find.descendant(
        of: find.descendant(
          of: find.byType(MiniPlayerBar),
          matching: find.byType(SkipArrowButton),
        ),
        matching: find.byType(IconButton),
      ),
    );
    expect(miniSkipBtn.style?.splashFactory, NoSplash.splashFactory);
    expect(
      miniSkipBtn.style?.overlayColor?.resolve({WidgetState.pressed}),
      Colors.transparent,
    );

    // Tapping near the outer edge of MiniPlayerBar's PlayPauseButton (or its
    // trailing margin) must toggle playback without opening NowPlayingScreen.
    final miniPlayFinder = find.descendant(
      of: find.byType(MiniPlayerBar),
      matching: find.byType(PlayPauseButton),
    );
    expect(tester.getSize(miniPlayFinder), const Size(48, 48));
    await tester.tapAt(tester.getTopRight(miniPlayFinder) + const Offset(-1, 1));
    await tester.pumpAndSettle();
    expect(handler.playCount, 1);
    expect(find.byType(NowPlayingScreen), findsNothing);

    await tester.tapAt(
      tester.getRect(miniPlayFinder).centerRight + const Offset(2, 0),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);

    final miniNavInkWell = tester.widget<InkWell>(
      find.ancestor(
        of: find.text('Ch 1 • Opening'),
        matching: find.byType(InkWell),
      ),
    );
    expect(miniNavInkWell.splashFactory, NoSplash.splashFactory);
    expect(
      miniNavInkWell.overlayColor?.resolve({WidgetState.pressed}),
      Colors.transparent,
    );
  });

  testWidgets(
      'SkipArrowButton spins only the arrow and chapter buttons nudge on tap',
      (tester) async {
    final handler = _FakeAudioHandler();
    const ch = Chapter(
      id: 'ch-0',
      bookId: 'b1',
      indexNum: 0,
      title: 'Chapter 01: Opening',
      filePath: '/tmp/01.mp3',
      startOffsetMs: 0,
      durationMs: 120000,
    );
    final details = BookWithDetails(
      book: const Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 120000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: const [ch],
      bookmarks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              ActivePlaybackSnapshot(
                book: details,
                currentChapterIndex: 0,
                positionInChapterMs: 15000,
                globalPositionMs: 15000,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const NowPlayingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap Back 15s -> spins arrow counter-clockwise & grows mid-pulse while text stays unrotated.
    await tester.tap(find.byTooltip('Back 15s'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(handler.skippedSeconds, [-15]);

    final backTransforms = tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byTooltip('Back 15s'),
            matching: find.byType(Transform),
          ),
        )
        .toList();
    // [0] is scale Transform (> 1.0), [1] is rotate Transform (cos < 1.0, sin < 0.0).
    expect(backTransforms[0].transform.storage[0], greaterThan(1.0));
    expect(backTransforms[1].transform.storage[0], lessThan(1.0));
    expect(backTransforms[1].transform.storage[1], lessThan(0.0));
    // Text '15' is NOT inside the arrow's rotation Transform.
    expect(
      find.descendant(
        of: find.byWidget(backTransforms[1]),
        matching: find.text('15'),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();

    // Tap Forward 15s -> spins arrow clockwise (storage[1] > 0) and pulses scale.
    await tester.tap(find.byTooltip('Forward 15s'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(handler.skippedSeconds, [-15, 15]);
    final fwdTransforms = tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byTooltip('Forward 15s'),
            matching: find.byType(Transform),
          ),
        )
        .toList();
    expect(fwdTransforms[0].transform.storage[0], greaterThan(1.0));
    expect(fwdTransforms[1].transform.storage[0], lessThan(1.0));
    expect(fwdTransforms[1].transform.storage[1], greaterThan(0.0));
    await tester.pumpAndSettle();

    // Tap Next chapter -> nudges right & grows mid-animation, then returns to rest.
    await tester.tap(find.byTooltip('Next chapter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 155));
    expect(handler.nextCount, 1);

    final nudgeMid = tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byTooltip('Next chapter'),
            matching: find.byType(Transform),
          ),
        )
        .toList();
    expect(nudgeMid[0].transform.getTranslation().x, greaterThan(4.0));
    expect(nudgeMid[1].transform.storage[0], greaterThan(1.0));

    await tester.pumpAndSettle();
    final nudgeEnd = tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byTooltip('Next chapter'),
            matching: find.byType(Transform),
          ),
        )
        .toList();
    expect(nudgeEnd[0].transform.getTranslation().x, closeTo(0.0, 0.01));
    expect(nudgeEnd[1].transform.storage[0], closeTo(1.0, 0.01));

    // Verify SkipArrowButton and chapter skip buttons suppress tap overlays.
    expect(find.byType(SkipArrowButton), findsNWidgets(2));
    for (final tooltip in const [
      'Previous chapter',
      'Back 15s',
      'Forward 15s',
      'Next chapter',
    ]) {
      final btn = tester.widget<IconButton>(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == tooltip),
      );
      expect(btn.style?.splashFactory, NoSplash.splashFactory);
      expect(
        btn.style?.overlayColor?.resolve({WidgetState.pressed}),
        Colors.transparent,
      );
    }
  });

  testWidgets(
      'PlayPauseButton morphs rounded icon and transitions circle to rounded square without scale pulse',
      (tester) async {
    var playing = false;
    var tapCount = 0;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          theme: buildVellumTheme('amber'),
          home: Scaffold(
            body: Center(
              child: PlayPauseButton(
                isPlaying: playing,
                size: 76,
                iconSize: 42,
                onTap: () {
                  tapCount++;
                  setState(() => playing = !playing);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Container findButtonContainer() => tester.widget<Container>(
          find.descendant(
            of: find.byType(PlayPauseButton),
            matching: find.byWidgetPredicate(
              (w) => w is Container && w.decoration is BoxDecoration,
            ),
          ),
        );

    CustomPaint findButtonPaint() => tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(PlayPauseButton),
            matching: find.byType(CustomPaint),
          ),
        );

    expect(
      (findButtonContainer().decoration as BoxDecoration).borderRadius,
      BorderRadius.circular(38),
    );
    expect((findButtonPaint().painter! as dynamic).progress, 0.0);
    expect(
      find.descendant(
        of: find.byType(PlayPauseButton),
        matching: find.byType(InkWell),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(PlayPauseButton),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );

    await tester.tap(find.byType(PlayPauseButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    expect(tapCount, 1);
    final midProgress = (findButtonPaint().painter! as dynamic).progress as double;
    expect(midProgress, greaterThan(0.0));
    expect(midProgress, lessThan(1.0));

    await tester.pumpAndSettle();

    expect(
      (findButtonContainer().decoration as BoxDecoration).borderRadius,
      BorderRadius.circular(76 * 0.28),
    );
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    expect((findButtonPaint().painter! as dynamic).progress, 1.0);
  });

  testWidgets(
      'PlayPauseButton snaps immediately while TickerMode is disabled (offstage route)',
      (tester) async {
    var playing = false;
    var tickerEnabled = false;
    late StateSetter rebuild;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return MaterialApp(
            theme: buildVellumTheme('amber'),
            home: Scaffold(
              body: TickerMode(
                enabled: tickerEnabled,
                child: Center(
                  child: PlayPauseButton(
                    isPlaying: playing,
                    size: 40,
                    iconSize: 22,
                    onTap: () {},
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );

    // State changes while route is hidden (TickerMode disabled).
    rebuild(() => playing = true);
    await tester.pump();

    // Route becomes visible again -> must already be at target state immediately.
    rebuild(() => tickerEnabled = true);
    await tester.pump();

    final container = tester.widget<Container>(
      find.descendant(
        of: find.byType(PlayPauseButton),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration is BoxDecoration,
        ),
      ),
    );
    expect(
      (container.decoration as BoxDecoration).borderRadius,
      BorderRadius.circular(40 * 0.28),
    );
    final customPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(PlayPauseButton),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((customPaint.painter! as dynamic).progress, 1.0);
  });

  testWidgets(
      'MiniPlayerBar PlayPauseButton updates while covered by NowPlayingScreen and shows new state on frame 1 of pop',
      (tester) async {
    const ch = Chapter(
      id: 'c1',
      bookId: 'b1',
      indexNum: 0,
      title: 'Chapter 1',
      filePath: '/tmp/ch1.mp3',
      startOffsetMs: 0,
      durationMs: 60000,
    );
    const bookDetails = BookWithDetails(
      book: Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 60000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: [ch],
      bookmarks: [],
    );

    final snapController =
        StreamController<ActivePlaybackSnapshot>.broadcast();
    addTearDown(snapController.close);

    ActivePlaybackSnapshot makeSnap(bool isPlaying) => ActivePlaybackSnapshot(
          book: bookDetails,
          currentChapterIndex: 0,
          positionInChapterMs: 1000,
          globalPositionMs: 1000,
          isPlaying: isPlaying,
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier(const [bookDetails])),
          playbackSnapshotProvider.overrideWith((ref) async* {
            yield makeSnap(true);
            yield* snapController.stream;
          }),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open NowPlayingScreen by tapping the MiniPlayerBar.
    await tester.tap(find.byType(MiniPlayerBar));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    // Drag down on NowPlayingScreen to dismiss, then swipe up on MiniPlayerBar to reopen.
    await tester.drag(find.byType(NowPlayingScreen), const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);

    await tester.fling(find.byType(MiniPlayerBar), const Offset(0, -120), 600);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    // Pause while NowPlayingScreen covers LibraryScreen (TickerMode disabled).
    snapController.add(makeSnap(false));
    await tester.pumpAndSettle();

    // Confirm NowPlayingScreen shows paused state AND offstage MiniPlayerBar
    // already snapped while covered.
    final nowPlayingPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.descendant(
          of: find.byType(NowPlayingScreen),
          matching: find.byType(PlayPauseButton),
        ),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((nowPlayingPaint.painter! as dynamic).progress, 0.0);

    final offstageMiniButton = find.descendant(
      of: find.byType(MiniPlayerBar, skipOffstage: false),
      matching: find.byType(PlayPauseButton, skipOffstage: false),
      skipOffstage: false,
    );
    final offstageMiniPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: offstageMiniButton,
        matching: find.byType(CustomPaint, skipOffstage: false),
        skipOffstage: false,
      ),
    );
    expect(
      (offstageMiniPaint.painter! as dynamic).progress,
      0.0,
      reason: 'MiniPlayerBar must already be updated while covered',
    );

    // Exit NowPlayingScreen back to LibraryScreen and inspect frame 1 of pop.
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pump();

    final miniButton = find.descendant(
      of: find.byType(MiniPlayerBar),
      matching: find.byType(PlayPauseButton),
    );
    final container = tester.widget<Container>(
      find.descendant(
        of: miniButton,
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration is BoxDecoration,
        ),
      ),
    );
    final customPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: miniButton,
        matching: find.byType(CustomPaint),
      ),
    );

    expect(
      (container.decoration as BoxDecoration).borderRadius,
      BorderRadius.circular(20),
    );
    expect((customPaint.painter! as dynamic).progress, 0.0);

    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);
    expect((customPaint.painter! as dynamic).progress, 0.0);
  });

  testWidgets(
      'LibraryScreen toggles Grid <-> List showing current icon and supports grouping pills',
      (tester) async {
    BookWithDetails book(
      String id,
      String title, {
      String? author,
      String? narrator,
      String? series,
      String? idx,
    }) =>
        BookWithDetails(
          book: Book(
            id: id,
            rootId: 'r1',
            rawAlbum: title,
            displayTitle: title,
            author: author,
            narrator: narrator,
            seriesName: series,
            seriesIndex: idx,
            folderPath: '/tmp/$id',
            totalDurationMs: 60000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: 'h-$id',
            addedAtMs: 0,
          ),
          chapters: const [
            Chapter(
              id: 'c1',
              bookId: 'b',
              indexNum: 0,
              title: 'Ch 1',
              filePath: '/tmp/01.mp3',
              startOffsetMs: 0,
              durationMs: 60000,
            ),
          ],
        );

    final books = [
      book(
        '1',
        'Prisoner of Azkaban',
        author: 'J.K. Rowling',
        narrator: 'Stephen Fry',
        series: 'Harry Potter',
        idx: '3',
      ),
      book(
        '2',
        'Philosopher Stone',
        author: 'J.K. Rowling',
        narrator: 'Stephen Fry',
        series: 'Harry Potter',
        idx: '1',
      ),
      book(
        '3',
        'The Hobbit',
        author: 'J.R.R. Tolkien',
        narrator: 'Andy Serkis',
      ),
    ];

    await tester.binding.setSurfaceSize(const Size(400, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier(books)),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Starts in 2-column Grid view on a 400dp phone (3rd book wraps to row 1).
    expect(find.byTooltip('Grid view'), findsOneWidget);
    expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
    final grid2Row0Y =
        tester.getTopLeft(find.byType(BookGridCard).at(0)).dy;
    expect(
      tester.getTopLeft(find.byType(BookGridCard).at(2)).dy,
      greaterThan(grid2Row0Y),
    );

    // Tap -> 3-column grid view -> verify all 3 books sit side-by-side on row 0.
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('3-column grid view'), findsOneWidget);
    expect(find.byIcon(Icons.apps_rounded), findsOneWidget);
    final row0Y = tester.getTopLeft(find.byType(BookGridCard).at(0)).dy;
    expect(
      tester.getTopLeft(find.byType(BookGridCard).at(1)).dy,
      moreOrLessEquals(row0Y, epsilon: 2),
    );
    expect(
      tester.getTopLeft(find.byType(BookGridCard).at(2)).dy,
      moreOrLessEquals(row0Y, epsilon: 2),
    );

    // Tap -> List view.
    await tester.tap(find.byTooltip('3-column grid view'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('List view'), findsOneWidget);
    expect(find.byIcon(Icons.view_agenda_rounded), findsOneWidget);

    // Add Folder button is replaced by Sort when the library has books.
    expect(find.text('Add Folder'), findsNothing);
    expect(find.text('Sort'), findsOneWidget);

    // Open Sort modal -> select Series -> groups with natural numeric order.
    await tester.tap(find.text('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Harry Potter'), findsOneWidget);
    expect(find.text('Standalone'), findsOneWidget);
    final p1 = tester.getTopLeft(find.text('Philosopher Stone'));
    final p3 = tester.getTopLeft(find.text('Prisoner of Azkaban'));
    expect(p1.dy, lessThan(p3.dy));

    // Switch grouping to Author and Narrator via Sort modal.
    await tester.tap(find.byTooltip('Sort and display'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Author').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('J.K. Rowling'), findsOneWidget);
    expect(find.text('J.R.R. Tolkien'), findsOneWidget);

    await tester.tap(find.byTooltip('Sort and display'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Author').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Narrator').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Stephen Fry'), findsOneWidget);
    expect(find.text('Andy Serkis'), findsOneWidget);

    // Tap List icon -> switches back to Grid view.
    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Grid view'), findsOneWidget);
  });

  testWidgets(
      'NowPlayingScreen Sleep Timer sheet sets countdown, +5m, end of chapter, and Off',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);

    const ch = Chapter(
      id: 'c1',
      bookId: 'b1',
      indexNum: 0,
      title: 'Chapter 01: Opening',
      filePath: '/tmp/01.mp3',
      startOffsetMs: 0,
      durationMs: 120000,
    );
    const details = BookWithDetails(
      book: Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 120000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: [ch],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              const ActivePlaybackSnapshot(
                book: details,
                currentChapterIndex: 0,
                positionInChapterMs: 5000,
                globalPositionMs: 5000,
                isPlaying: true,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const NowPlayingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Sleep timer'), findsOneWidget);
    await tester.tap(find.byTooltip('Sleep timer'));
    await tester.pumpAndSettle();

    expect(find.text('Sleep Timer'), findsOneWidget);
    const chips = [
      '5 min',
      '15 min',
      '30 min',
      '45 min',
      '1 hr',
      '2 hr',
      '6 hr',
      'Custom',
    ];
    for (final chip in chips) {
      expect(find.text(chip), findsOneWidget);
    }
    final firstChipSize = tester.getSize(
      find.ancestor(of: find.text('5 min'), matching: find.byType(OutlinedButton)),
    );
    for (final chip in chips) {
      final size = tester.getSize(
        find.ancestor(of: find.text(chip), matching: find.byType(OutlinedButton)),
      );
      expect(size.width, moreOrLessEquals(firstChipSize.width, epsilon: 0.5));
      expect(size.height, moreOrLessEquals(firstChipSize.height, epsilon: 0.5));
    }

    await tester.tap(find.text('15 min'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Sleep timer active'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('15:00')), findsOneWidget);

    // Custom chip opens the 2-input Hour/Minute modal.
    await tester.tap(find.byTooltip('Sleep timer active'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    expect(find.text('Custom Timer'), findsOneWidget);
    final hoursField = find.byType(TextField).at(0);
    final minutesField = find.byType(TextField).at(1);
    await tester.enterText(hoursField, '1');
    await tester.enterText(minutesField, '15');
    await tester.pump();
    await tester.tap(find.text('Update timer'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('1:15:00')), findsOneWidget);

    await tester.tap(find.byTooltip('Sleep timer active'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+5m'));
    await tester.pump();
    expect(handler.currentSleepTimer.remaining.inSeconds, greaterThan(19 * 60));

    await tester.tap(find.text('End of current chapter'));
    await tester.pumpAndSettle();
    expect(find.text('Chapter'), findsOneWidget);

    await tester.tap(find.byTooltip('Sleep timer active'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Sleep timer'), findsOneWidget);
    expect(find.text('Chapter'), findsNothing);
  });

  testWidgets(
      'LibraryScreen expands Shelf and Stack folders in place and collapses cleanly',
      (tester) async {
    BookWithDetails makeBook(
      String id,
      String title, {
      String? author,
      String? narrator,
      String? series,
      String? idx,
    }) =>
        BookWithDetails(
          book: Book(
            id: id,
            rootId: 'r1',
            rawAlbum: title,
            displayTitle: title,
            author: author,
            narrator: narrator,
            seriesName: series,
            seriesIndex: idx,
            folderPath: '/tmp/$id',
            totalDurationMs: 60000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: 'h-$id',
            addedAtMs: 0,
          ),
          chapters: const [
            Chapter(
              id: 'c1',
              bookId: 'b',
              indexNum: 0,
              title: 'Ch 1',
              filePath: '/tmp/01.mp3',
              startOffsetMs: 0,
              durationMs: 60000,
            ),
          ],
        );

    final books = [
      makeBook(
        '1',
        'Prisoner of Azkaban',
        author: 'J.K. Rowling',
        narrator: 'Stephen Fry',
        series: 'Harry Potter',
        idx: '3',
      ),
      makeBook(
        '2',
        'Philosopher Stone',
        author: 'J.K. Rowling',
        narrator: 'Stephen Fry',
        series: 'Harry Potter',
        idx: '1',
      ),
      makeBook(
        '3',
        'The Hobbit',
        author: 'J.R.R. Tolkien',
        narrator: 'Andy Serkis',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier(books)),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No sort/display chips on main screen; Sort opens tiny modal.
    expect(find.text('Shelf'), findsNothing);
    expect(find.text('Stack'), findsNothing);
    await tester.tap(find.byTooltip('Sort and display'));
    await tester.pumpAndSettle();

    // Group Singles sits bottom-left below Sort mode; Done sits bottom-right.
    expect(
      tester.getCenter(find.text('Group Singles')).dy,
      greaterThan(tester.getCenter(find.text('All')).dy),
    );
    expect(
      tester.getCenter(find.text('Done')).dy,
      moreOrLessEquals(
        tester.getCenter(find.text('Group Singles')).dy,
        epsilon: 4,
      ),
    );
    expect(
      tester.getCenter(find.text('Done')).dx,
      greaterThan(tester.getCenter(find.text('Group Singles')).dx),
    );
    expect(
      tester.getCenter(find.text('All')).dy,
      moreOrLessEquals(tester.getCenter(find.text('Inline')).dy, epsilon: 2),
    );

    // Tapping disabled Display dropdown does nothing while Sort mode is All.
    await tester.tap(find.text('Inline'));
    await tester.pumpAndSettle();
    expect(find.text('Shelf'), findsNothing);

    // Open Sort mode dropdown: menu width and selected text x stay identical.
    final triggerTextLeft = tester.getTopLeft(find.text('All')).dx;
    final triggerBoxSize = tester.getSize(
      find.ancestor(of: find.text('All'), matching: find.byType(DecoratedBox)).first,
    );
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('All').last).dx,
      moreOrLessEquals(triggerTextLeft, epsilon: 0.5),
    );
    final openMenuMaterial = tester.widget<Material>(
      find.ancestor(of: find.text('Series').last, matching: find.byType(Material)).first,
    );
    expect(openMenuMaterial.borderRadius, BorderRadius.circular(16));
    expect(
      tester.getSize(
        find.ancestor(of: find.text('Series').last, matching: find.byType(Material)).first,
      ).width,
      moreOrLessEquals(triggerBoxSize.width, epsilon: 0.5),
    );

    // Choose Series -> Display dropdown enables; choose Shelf.
    await tester.tap(find.text('Series').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Inline').last);
    await tester.pumpAndSettle();
    expect(find.text('Shelf'), findsOneWidget);
    await tester.tap(find.text('Shelf').last);
    await tester.pumpAndSettle();

    // Library behind modal has not updated until Done is pressed.
    expect(find.byType(ShelfFolderTile), findsNothing);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byType(ShelfFolderTile), findsNWidgets(2));
    expect(find.text('Harry Potter'), findsOneWidget);
    expect(find.text('Standalone'), findsOneWidget);
    expect(find.byType(BookGridCard), findsNothing);

    // Expand Harry Potter shelf in place -> spines widen first, then fly into Grid slots.
    await tester.tap(find.text('Harry Potter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(FolderFlightOverlay),
      ),
      findsOneWidget,
    );
    final earlyWidth = tester
        .getSize(
          find
              .descendant(
                of: find.byType(FolderFlightOverlay),
                matching: find.byType(BookCover),
              )
              .first,
        )
        .width;
    expect(earlyWidth, lessThan(50));

    await tester.pump(const Duration(milliseconds: 280));
    final widenedWidth = tester
        .getSize(
          find
              .descendant(
                of: find.byType(FolderFlightOverlay),
                matching: find.byType(BookCover),
              )
              .first,
        )
        .width;
    expect(widenedWidth, greaterThan(earlyWidth));
    expect(widenedWidth, greaterThanOrEqualTo(60));

    // Advance into fade-in window (t ~ 0.72): series # badge is visibly fading
    // in ON TOP of the flying cover inside FolderFlightOverlay (0 < op < 1).
    await tester.pump(const Duration(milliseconds: 400));
    final badgeOpacity = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.descendant(
              of: find.byType(FolderFlightOverlay),
              matching: find.text('1'),
            ),
            matching: find.byType(Opacity),
          ),
        )
        .map((o) => o.opacity)
        .reduce((a, b) => a < b ? a : b);
    expect(badgeOpacity, greaterThan(0.0));
    expect(badgeOpacity, lessThan(1.0));

    await tester.pumpAndSettle();
    expect(find.byType(FolderFlightOverlay), findsNothing);
    expect(find.byType(ShelfFolderTile), findsNothing);
    expect(find.text('Standalone'), findsNothing);
    expect(find.text('Harry Potter'), findsOneWidget);
    expect(find.byType(BookGridCard), findsNWidgets(2));
    expect(find.text('1'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Harry Potter #1'), findsNothing);
    expect(find.text('Philosopher Stone'), findsAtLeastNWidgets(1));
    expect(find.text('Prisoner of Azkaban'), findsAtLeastNWidgets(1));
    expect(find.text('The Hobbit'), findsNothing);

    // Toggle Grid -> 3-column grid -> List while expanded in place.
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('3-column grid view'), findsOneWidget);
    expect(find.byType(BookGridCard), findsNWidgets(2));
    await tester.tap(find.byTooltip('3-column grid view'));
    await tester.pumpAndSettle();
    expect(find.byType(BookListTile), findsNWidgets(2));

    // Collapse back to all shelves via inline back header (reverse flight).
    // LIBRARY (3) and Sort · Series must stay at opacity 1.0 mid-collapse.
    await tester.tap(find.text('Harry Potter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(FolderFlightOverlay), findsOneWidget);
    final sortLabelOpacity = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.text('Sort · Series').first,
            matching: find.byType(Opacity),
          ),
        )
        .map((o) => o.opacity)
        .reduce((a, b) => a < b ? a : b);
    expect(sortLabelOpacity, 1.0);
    await tester.pumpAndSettle();
    expect(find.byType(FolderFlightOverlay), findsNothing);
    expect(find.byType(ShelfFolderTile), findsNWidgets(2));
    expect(find.byType(BookListTile), findsNothing);

    // Switch to Author + Stack via Sort modal.
    await tester.tap(find.byTooltip('Sort and display'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Author').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shelf').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stack').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byType(StackFolderCard), findsNWidgets(2));
    expect(find.text('J.K. Rowling'), findsOneWidget);
    expect(find.text('J.R.R. Tolkien'), findsOneWidget);

    // Expand J.R.R. Tolkien stack in place -> Frame 1 keeps destination titles
    // hidden (no split-second flash after prior animation) while books fly.
    await tester.tap(find.text('J.R.R. Tolkien'));
    await tester.pump();
    final hiddenTitleOpacity = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.textContaining('Andy Serkis'),
            matching: find.byType(Opacity),
          ),
        )
        .map((o) => o.opacity)
        .reduce((a, b) => a < b ? a : b);
    expect(hiddenTitleOpacity, 0.0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(FolderFlightOverlay), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(FolderFlightOverlay), findsNothing);
    expect(find.byType(StackFolderCard), findsNothing);
    expect(find.text('J.K. Rowling'), findsNothing);
    expect(find.text('J.R.R. Tolkien'), findsOneWidget);
    expect(find.byType(BookListTile), findsNWidgets(1));
    expect(find.text('The Hobbit'), findsAtLeastNWidgets(1));
    expect(find.text('Philosopher Stone'), findsNothing);

    // No AppBar back button next to Vellum; collapse back via category header.
    expect(find.byTooltip('Back to folders'), findsNothing);
    await tester.tap(find.text('J.R.R. Tolkien'));
    await tester.pumpAndSettle();
    expect(find.byType(StackFolderCard), findsNWidgets(2));
  });

  testWidgets(
      'LibraryScreen multi-select edits shared metadata and auto-numbers Book # in tap order',
      (tester) async {
    final books = [
      for (final item in const [
        (id: 'b1', title: 'Alpha Book', author: 'Old Author A', narrator: 'Shared Reader'),
        (id: 'b2', title: 'Beta Book', author: 'Old Author B', narrator: 'Shared Reader'),
        (id: 'b3', title: 'Gamma Book', author: 'Other Author', narrator: 'Other Reader'),
      ])
        BookWithDetails(
          book: Book(
            id: item.id,
            rootId: 'r1',
            rawAlbum: item.title,
            displayTitle: item.title,
            author: item.author,
            narrator: item.narrator,
            folderPath: '/tmp/${item.id}',
            totalDurationMs: 60000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: 'h-${item.id}',
            addedAtMs: 1,
          ),
          chapters: [
            Chapter(
              id: 'c-${item.id}',
              bookId: item.id,
              indexNum: 0,
              title: 'Chapter 1',
              filePath: '/tmp/${item.id}/01.mp3',
              startOffsetMs: 0,
              durationMs: 60000,
            ),
          ],
          bookmarks: const [],
        ),
    ];
    final fakeController = _FakeLibraryController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier(books)),
          libraryControllerProvider.overrideWithValue(fakeController),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Long-press Beta Book first (#1), then tap Alpha Book (#2).
    await tester.longPress(find.text('Beta Book').first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('Alpha Book').first);
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit selected'));
    await tester.pumpAndSettle();

    expect(find.text('Edit 2 Books'), findsOneWidget);
    // Narrator is shared across both selected books; Author is mixed.
    expect(find.text('Shared Reader'), findsOneWidget);
    expect(find.text('Multiple values'), findsAtLeastNWidgets(1));

    // Edit Author + Series (leaving Narrator alone so Shared Reader stays).
    await tester.enterText(
      find.widgetWithText(TextField, 'Author'),
      'J.K. Rowling',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Series'),
      'Potter',
    );
    await tester.pump();

    // Enable Number in order and change Start at from 1 -> 4.
    await tester.ensureVisible(find.text('Number in order'));
    await tester.tap(find.text('Number in order'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextField, '1'));
    await tester.enterText(
      find.widgetWithText(TextField, '1'),
      '4',
    );
    await tester.pump();

    // Verify order preview shows #4 Beta Book and #5 Alpha Book, then swap them.
    final previewList = find.byType(ReorderableListView);
    expect(
      find.descendant(of: previewList, matching: find.text('4')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: previewList, matching: find.text('5')),
      findsOneWidget,
    );
    final lastHandle = find.byIcon(Icons.drag_handle_rounded).last;
    await tester.ensureVisible(lastHandle);
    await tester.pumpAndSettle();
    await tester.timedDrag(
      lastHandle,
      const Offset(0, -70),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Selection exits cleanly and batch patch preserves tap/reordered Book #s.
    expect(find.text('2 selected'), findsNothing);
    expect(fakeController.lastUpdatedBooks?.map((b) => b.id).toList(), ['b2', 'b1']);
    expect(fakeController.lastUpdateAuthor, isTrue);
    expect(fakeController.lastAuthor, 'J.K. Rowling');
    expect(fakeController.lastUpdateNarrator, isFalse);
    expect(fakeController.lastUpdateSeriesName, isTrue);
    expect(fakeController.lastSeriesName, 'Potter');
    expect(fakeController.lastSeriesIndices, {'b1': '4', 'b2': '5'});
  });

  testWidgets(
      'LibraryScreen animates >8 shelf books, preserves scrolled collapse offset, and toggles Group Singles',
      (tester) async {
    final books = <BookWithDetails>[
      for (var i = 1; i <= 12; i++)
        BookWithDetails(
          book: Book(
            id: 'big_$i',
            rootId: 'r1',
            rawAlbum: 'Big Book $i',
            displayTitle: 'Big Book $i',
            author: 'Series Author',
            narrator: 'Series Reader',
            seriesName: 'Big Series',
            seriesIndex: '$i',
            folderPath: '/tmp/big_$i',
            totalDurationMs: 60000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: 'h-big-$i',
            addedAtMs: i,
          ),
          chapters: [
            Chapter(
              id: 'c-big-$i',
              bookId: 'big_$i',
              indexNum: 0,
              title: 'Chapter 1',
              filePath: '/tmp/big_$i/01.mp3',
              startOffsetMs: 0,
              durationMs: 60000,
            ),
          ],
          bookmarks: const [],
        ),
      const BookWithDetails(
        book: Book(
          id: 'solo_series',
          rootId: 'r1',
          rawAlbum: 'Solo From Series',
          displayTitle: 'Solo From Series',
          author: 'One Author',
          narrator: 'One Reader',
          seriesName: 'Single Series',
          seriesIndex: '1',
          folderPath: '/tmp/solo_series',
          totalDurationMs: 60000,
          formatKind: AudiobookFormat.multiFile,
          contentHash: 'h-solo-s',
          addedAtMs: 20,
        ),
        chapters: [
          Chapter(
            id: 'c-solo-s',
            bookId: 'solo_series',
            indexNum: 0,
            title: 'Chapter 1',
            filePath: '/tmp/solo_series/01.mp3',
            startOffsetMs: 0,
            durationMs: 60000,
          ),
        ],
      ),
      const BookWithDetails(
        book: Book(
          id: 'pure_standalone',
          rootId: 'r1',
          rawAlbum: 'Pure Standalone',
          displayTitle: 'Pure Standalone',
          author: 'Other Author',
          narrator: 'Other Reader',
          folderPath: '/tmp/pure_standalone',
          totalDurationMs: 60000,
          formatKind: AudiobookFormat.multiFile,
          contentHash: 'h-pure',
          addedAtMs: 21,
        ),
        chapters: [
          Chapter(
            id: 'c-pure',
            bookId: 'pure_standalone',
            indexNum: 0,
            title: 'Chapter 1',
            filePath: '/tmp/pure_standalone/01.mp3',
            startOffsetMs: 0,
            durationMs: 60000,
          ),
        ],
      ),
    ];

    await tester.binding.setSurfaceSize(const Size(400, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier(books)),
          libraryControllerProvider.overrideWithValue(_FakeLibraryController()),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Series + Shelf via Sort & Display dialog.
    await tester.tap(find.byTooltip('Sort and display'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inline').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shelf').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Initially 3 shelves: Big Series (with +N gilt bookend), Single Series, Standalone.
    expect(find.byType(ShelfFolderTile), findsNWidgets(3));
    expect(find.textContaining('+'), findsAtLeastNWidgets(1));
    final bigShelf = find.ancestor(
      of: find.text('Big Series'),
      matching: find.byType(ShelfFolderTile),
    );
    final visibleShelfSpines = tester
        .widgetList(
          find.descendant(
            of: bigShelf,
            matching: find.byType(BookSpineGraphic),
          ),
        )
        .length;
    expect(visibleShelfSpines, greaterThanOrEqualTo(8));
    expect(visibleShelfSpines, lessThan(12));

    // Expand Big Series -> ONLY visible shelf spines fly in FolderFlightOverlay
    // (+N overflow books fade cleanly in place instead of spawning out of +N).
    await tester.tap(find.text('Big Series'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(FolderFlightOverlay), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(FolderFlightOverlay),
        matching: find.byType(BookCover),
      ),
      findsNWidgets(visibleShelfSpines),
    );
    await tester.pumpAndSettle();

    // Switch to 3-column grid view and verify FolderFlightOverlay renders compact
    // series badges (20dp) matching BookGridCard(compact: true) when expanding/collapsing.
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('3-column grid view'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final compactFlightBadge = tester.widget<BookSeriesBadge>(
      find
          .descendant(
            of: find.byType(FolderFlightOverlay),
            matching: find.byType(BookSeriesBadge),
          )
          .first,
    );
    expect(compactFlightBadge.compact, isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Big Series'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    final expandCompactBadge = tester.widget<BookSeriesBadge>(
      find
          .descendant(
            of: find.byType(FolderFlightOverlay),
            matching: find.byType(BookSeriesBadge),
          )
          .first,
    );
    expect(expandCompactBadge.compact, isTrue);
    await tester.pumpAndSettle();
    // Switch back to 2-col Grid before rest of test flow.
    await tester.tap(find.byTooltip('3-column grid view'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();

    // Scroll down inside expanded grid, then collapse via system Back (PopScope).
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    // Frame 1 immediately after _collapseFolder(): fading expanded CustomScrollView
    // must keep its scrolled offset (> 0) instead of jumping/flashing to top.
    await tester.pump();
    final reverseScrollViews = tester.widgetList<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    final preservedOffsets = reverseScrollViews
        .where((sv) => sv.controller != null)
        .map((sv) => sv.controller!.initialScrollOffset)
        .toList();
    expect(preservedOffsets, isNotEmpty);
    expect(preservedOffsets.first, greaterThan(100));

    await tester.pumpAndSettle();
    expect(find.byType(ShelfFolderTile), findsNWidgets(3));

    // Toggle Group Singles -> merges Single Series + Standalone into Single Books.
    await tester.tap(find.byTooltip('Sort and display'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group Singles'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byType(ShelfFolderTile), findsNWidgets(2));
    expect(find.text('Big Series'), findsOneWidget);
    expect(find.text('Single Books'), findsOneWidget);
    expect(find.text('Single Series'), findsNothing);
    expect(find.text('Standalone'), findsNothing);
  });

  test('Android notification drawables, R8 keep rules, and Play-safe manifest', () {
    expect(
      File('android/app/src/main/res/drawable/ic_media_replay.xml').existsSync(),
      isTrue,
    );
    expect(
      File('android/app/src/main/res/drawable/ic_media_forward_arrow.xml')
          .existsSync(),
      isTrue,
    );
    expect(
      File('android/app/src/main/res/drawable/ic_notification.xml').existsSync(),
      isTrue,
    );
    final keepXml = File('android/app/src/main/res/raw/keep.xml');
    expect(keepXml.existsSync(), isTrue);
    final keepContents = keepXml.readAsStringSync();
    expect(keepContents, contains('@drawable/ic_notification'));
    expect(keepContents, contains('@drawable/ic_media_replay'));
    expect(keepContents, contains('@drawable/ic_media_forward_arrow'));
    expect(keepContents, contains('@drawable/audio_service_*'));
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, isNot(contains('MANAGE_EXTERNAL_STORAGE')));
    // The party relies on the media notification staying in the foreground,
    // not a separate "remote messaging" service (a Play policy risk).
    expect(manifest, isNot(contains('FOREGROUND_SERVICE_REMOTE_MESSAGING')));
    expect(manifest, isNot(contains('remoteMessaging')));
    expect(manifest, contains('android:foregroundServiceType="mediaPlayback"'));
  });

  testWidgets('LibraryScreen PopScope closes search without exiting route',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);
    final book = BookWithDetails(
      book: const Book(
        id: 'b_dune',
        rootId: 'r1',
        rawAlbum: 'Dune',
        displayTitle: 'Dune',
        author: 'Frank Herbert',
        folderPath: '/tmp/dune',
        totalDurationMs: 600000,
        formatKind: AudiobookFormat.m4b,
        contentHash: 'h_dune',
        addedAtMs: 0,
      ),
      chapters: const [
        Chapter(
          id: 'c_dune_0',
          bookId: 'b_dune',
          indexNum: 0,
          title: 'Chapter 1: Arrakis',
          filePath: '/tmp/dune/dune.m4b',
          startOffsetMs: 0,
          durationMs: 600000,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier([book])),
          libraryControllerProvider.overrideWithValue(_FakeLibraryController()),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open search, type query matching nothing, then press system Back to close search.
    await tester.tap(find.byTooltip('Search library'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzznomatch');
    await tester.pumpAndSettle();
    expect(find.text('No matching audiobooks.'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Vellum'), findsOneWidget);
    expect(find.byType(BookGridCard), findsOneWidget);
  });

  testWidgets('NowPlayingScreen handles cramped height & high textScale',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final book = BookWithDetails(
      book: const Book(
        id: 'b_dune',
        rootId: 'r1',
        rawAlbum: 'Dune',
        displayTitle: 'Dune',
        author: 'Frank Herbert',
        folderPath: '/tmp/dune',
        totalDurationMs: 600000,
        formatKind: AudiobookFormat.m4b,
        contentHash: 'h_dune',
        addedAtMs: 0,
      ),
      chapters: const [
        Chapter(
          id: 'c_dune_0',
          bookId: 'b_dune',
          indexNum: 0,
          title: 'Chapter 1: Arrakis',
          filePath: '/tmp/dune/dune.m4b',
          startOffsetMs: 0,
          durationMs: 600000,
        ),
      ],
    );
    final snapshot = ActivePlaybackSnapshot(
      book: book,
      currentChapterIndex: 0,
      positionInChapterMs: 10000,
      globalPositionMs: 10000,
      isPlaying: false,
      isLoading: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          sleepTimerProvider.overrideWith(
            (ref) => Stream.value(const SleepTimerState.off()),
          ),
          playbackSnapshotProvider.overrideWith((ref) => Stream.value(snapshot)),
        ],
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: MaterialApp(
            theme: buildVellumTheme('amber'),
            home: const Column(
              children: [
                SkipArrowIcon(seconds: 120, isForward: true, size: 28),
                Expanded(child: NowPlayingScreen()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('120'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'MiniPlayerBar prevents duplicate NowPlayingScreen pushes on rapid tap and Pause',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);
    final book = BookWithDetails(
      book: const Book(
        id: 'b_dune',
        rootId: 'r1',
        rawAlbum: 'Dune',
        displayTitle: 'Dune',
        author: 'Frank Herbert',
        folderPath: '/tmp/dune',
        totalDurationMs: 600000,
        formatKind: AudiobookFormat.m4b,
        contentHash: 'h_dune',
        addedAtMs: 0,
      ),
      chapters: const [
        Chapter(
          id: 'c_dune_0',
          bookId: 'b_dune',
          indexNum: 0,
          title: 'Chapter 1: Arrakis',
          filePath: '/tmp/dune/dune.m4b',
          startOffsetMs: 0,
          durationMs: 600000,
        ),
      ],
    );
    final snapshot = ActivePlaybackSnapshot(
      book: book,
      currentChapterIndex: 0,
      positionInChapterMs: 10000,
      globalPositionMs: 10000,
      isPlaying: true,
      isLoading: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier([book])),
          libraryControllerProvider.overrideWithValue(_FakeLibraryController()),
          sleepTimerProvider.overrideWith(
            (ref) => Stream.value(const SleepTimerState.off()),
          ),
          playbackSnapshotProvider.overrideWith((ref) => Stream.value(snapshot)),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap the mini player twice rapidly before transition finishes.
    final miniFinder = find.descendant(
      of: find.byType(MiniPlayerBar),
      matching: find.text('Dune'),
    );
    await tester.tap(miniFinder);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(miniFinder, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingScreen), findsOneWidget);

    // Tap Pause inside NowPlayingScreen and ensure no duplicate opens.
    await tester.tap(
      find.descendant(
        of: find.byType(NowPlayingScreen),
        matching: find.byType(PlayPauseButton),
      ),
    );
    await tester.pumpAndSettle();

    expect(handler.pauseCount, 1);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
  });

  testWidgets(
      'LibraryScreen selection clears on blank tap and when exiting expanded folders',
      (tester) async {
    final books = [
      for (var i = 1; i <= 3; i++)
        BookWithDetails(
          book: Book(
            id: 's$i',
            rootId: 'r1',
            rawAlbum: 'Book $i',
            displayTitle: 'Book $i',
            author: 'Series Author',
            seriesName: 'Chronicles',
            folderPath: '/tmp/chronicles/$i',
            totalDurationMs: 60000,
            formatKind: AudiobookFormat.multiFile,
            contentHash: 'h-s$i',
            addedAtMs: i,
          ),
          chapters: [
            Chapter(
              id: 'cs$i',
              bookId: 's$i',
              indexNum: 0,
              title: 'Chapter 1',
              filePath: '/tmp/chronicles/$i/01.mp3',
              startOffsetMs: 0,
              durationMs: 60000,
            ),
          ],
        ),
    ];

    final settingsNotifier = _TestSettingsNotifier(
      const AppSettings(
        libraryGroupBy: LibraryGroupBy.series,
        libraryGroupStyle: LibraryGroupStyle.shelf,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(_FakeAudioHandler()),
          settingsProvider.overrideWith(() => settingsNotifier),
          libraryRootsProvider.overrideWith(_TestLibraryRootsNotifier.new),
          booksProvider.overrideWith(() => _TestBooksNotifier(books)),
          libraryControllerProvider.overrideWithValue(_FakeLibraryController()),
          playbackSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Expand Shelf folder "Chronicles".
    await tester.tap(find.text('Chronicles'));
    await tester.pumpAndSettle();
    expect(find.text('Book 1'), findsAtLeastNWidgets(1));

    // Select Book 1, then tap blank area at bottom of body to deselect.
    await tester.longPress(find.text('Book 1').last);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tapAt(const Offset(400, 500));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsNothing);

    // Re-select Book 1 and Book 2, then exit folder via section back header.
    await tester.longPress(find.text('Book 1').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book 2').last);
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    // First frame after starting collapse must already have selection cleared.
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('2 selected'), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.text('2'), findsNothing);

    await tester.pumpAndSettle();

    // Re-open folder and verify nothing remains selected.
    await tester.tap(find.text('Chronicles'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.text('2'), findsNothing);
  });

  testWidgets(
      'NowPlayingScreen speed pill opens PlaybackSpeedSheet and scales remaining time',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);

    const ch = Chapter(
      id: 'c1',
      bookId: 'b1',
      indexNum: 0,
      title: 'Chapter 1',
      filePath: '/tmp/01.mp3',
      startOffsetMs: 0,
      durationMs: 3600000,
    );
    const details = BookWithDetails(
      book: Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 3600000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: [ch],
    );

    final snapshotController =
        StreamController<ActivePlaybackSnapshot>.broadcast();
    addTearDown(snapshotController.close);

    ActivePlaybackSnapshot makeSnapshot(double speed) => ActivePlaybackSnapshot(
          book: details,
          currentChapterIndex: 0,
          positionInChapterMs: 0,
          globalPositionMs: 0,
          isPlaying: true,
          playbackSpeed: speed,
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          sleepTimerProvider.overrideWith(
            (ref) => Stream.value(const SleepTimerState.off()),
          ),
          playbackSnapshotProvider.overrideWith((ref) async* {
            yield makeSnapshot(1.0);
            yield* snapshotController.stream;
          }),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: const NowPlayingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(RegExp(r'1\.0x')), findsOneWidget);
    await tester.tap(find.byTooltip('Playback speed'));
    await tester.pumpAndSettle();

    expect(find.text('Playback Speed'), findsOneWidget);
    expect(find.text('1.5x'), findsOneWidget);
    final sheetFinder = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_PlaybackSpeedSheet',
    );
    final initialSheetSize = tester.getSize(sheetFinder);

    await tester.tap(find.text('1.5x'));
    await tester.pump();
    expect(handler.speedCalls, contains(1.5));

    // Simulate handler emitting updated snapshot at 1.5x (60m -> 40m left).
    snapshotController.add(makeSnapshot(1.5));
    await tester.pumpAndSettle();

    expect(find.text('40m left in book at 1.5x'), findsOneWidget);
    expect(tester.getSize(sheetFinder), initialSheetSize);

    await tester.tap(find.byTooltip('Faster (+0.05x)'));
    await tester.pump();
    expect(handler.speedCalls.last, 1.55);

    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(handler.speedCalls.last, 1.0);

    // Dismiss sheet and verify speed-scaled Book progress toggle on NowPlayingScreen.
    Navigator.of(tester.element(find.text('Playback Speed'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('00:00'));
    await tester.pump();
    expect(find.text('40m left'), findsOneWidget);
  });

  testWidgets(
      'PlaybackSpeedSheet aligns scale markers and highlights chips only on release',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);

    const ch = Chapter(
      id: 'c1',
      bookId: 'b1',
      indexNum: 0,
      title: 'Chapter 1',
      filePath: '/tmp/01.mp3',
      startOffsetMs: 0,
      durationMs: 3600000,
    );
    const details = BookWithDetails(
      book: Book(
        id: 'b1',
        rootId: 'r1',
        rawAlbum: 'Test Book',
        displayTitle: 'Test Book',
        folderPath: '/tmp',
        totalDurationMs: 3600000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: [ch],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsProvider.overrideWith(_TestSettingsNotifier.new),
          sleepTimerProvider.overrideWith(
            (ref) => Stream.value(const SleepTimerState.off()),
          ),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              const ActivePlaybackSnapshot(
                book: details,
                currentChapterIndex: 0,
                positionInChapterMs: 0,
                globalPositionMs: 0,
                isPlaying: true,
                playbackSpeed: 1.0,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showPlaybackSpeedSheet(context),
                child: const Text('Open Speed'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Speed'));
    await tester.pumpAndSettle();

    final scaleFinder = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_SpeedScaleLabels',
    );
    for (final label in ['0.5x', '1.0x', '2.0x', '3.0x']) {
      expect(
        find.descendant(of: scaleFinder, matching: find.text(label)),
        findsOneWidget,
      );
    }

    // Tapping on Slider at the horizontal center of the 1.0x / 2.0x scale labels
    // hits 1.0x and 2.0x directly.
    final sliderRect = tester.getRect(find.byType(Slider));
    final marker2x = tester.getCenter(
      find.descendant(of: scaleFinder, matching: find.text('2.0x')),
    );
    await tester.tapAt(Offset(marker2x.dx, sliderRect.center.dy));
    await tester.pumpAndSettle();
    expect(handler.speedCalls.last, 2.0);

    final marker1x = tester.getCenter(
      find.descendant(of: scaleFinder, matching: find.text('1.0x')),
    );
    await tester.tapAt(Offset(marker1x.dx, sliderRect.center.dy));
    await tester.pumpAndSettle();
    expect(handler.speedCalls.last, 1.0);

    // Drag from 1.0x to 2.0x: no preset chip should highlight while dragging,
    // and 2.0x should highlight once released.
    Color? chipBackground(double speed) {
      final label = '${speed}x';
      final buttons = find.ancestor(
        of: find.text(label).last,
        matching: find.byType(OutlinedButton),
      );
      return tester
          .widget<OutlinedButton>(buttons.first)
          .style
          ?.backgroundColor
          ?.resolve({});
    }

    final resetVisibilityFinder = find.ancestor(
      of: find.text('Reset'),
      matching: find.byType(Visibility),
    );
    Container readoutCard() => tester.widget<Container>(
          find
              .ancestor(
                of: find.byTooltip('Slower (-0.05x)'),
                matching: find.byType(Container),
              )
              .first,
        );
    Color? cardColor() => (readoutCard().decoration! as BoxDecoration).color;

    final unselectedBg = chipBackground(2.5);
    final gesture =
        await tester.startGesture(Offset(marker1x.dx, sliderRect.center.dy));
    await gesture.moveTo(Offset(marker2x.dx, sliderRect.center.dy));
    await tester.pump();

    expect(chipBackground(1.0), unselectedBg);
    expect(chipBackground(2.0), unselectedBg);
    expect(tester.widget<Visibility>(resetVisibilityFinder).visible, isFalse);
    expect(cardColor(), VellumPalette.surfaceElevated);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(chipBackground(2.0), isNot(unselectedBg));
    expect(tester.widget<Visibility>(resetVisibilityFinder).visible, isTrue);
    expect(cardColor(), isNot(VellumPalette.surfaceElevated));

    // Drag from 2.0x back to 1.0x: card highlight and Reset stay visible until release.
    final backGesture =
        await tester.startGesture(Offset(marker2x.dx, sliderRect.center.dy));
    await backGesture.moveTo(Offset(marker1x.dx, sliderRect.center.dy));
    await tester.pump();
    expect(tester.widget<Visibility>(resetVisibilityFinder).visible, isTrue);
    expect(cardColor(), isNot(VellumPalette.surfaceElevated));

    await backGesture.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Visibility>(resetVisibilityFinder).visible, isFalse);
    expect(cardColor(), VellumPalette.surfaceElevated);
  });

  testWidgets('SleepTimerSheet latches status card visibility to open state',
      (tester) async {
    final handler = _FakeAudioHandler();
    addTearDown(handler.disposeSleepTimer);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          sleepTimerProvider.overrideWith((ref) async* {
            yield handler.currentSleepTimer;
            yield* handler.sleepTimerStream;
          }),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSleepTimerSheet(context, hasChapter: true),
                child: const Text('Open Timer'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open while off -> selecting a preset should NOT pop open the status card mid-close.
    await tester.tap(find.text('Open Timer'));
    await tester.pumpAndSettle();
    expect(find.text('+5m'), findsNothing);

    await tester.tap(find.text('15 min'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('+5m'), findsNothing);
    expect(find.text('Off'), findsNothing);
    await tester.pumpAndSettle();

    // Re-open while active -> status card IS visible and stays visible while Off closes.
    await tester.tap(find.text('Open Timer'));
    await tester.pumpAndSettle();
    expect(find.text('+5m'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);

    await tester.tap(find.text('Off'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('+5m'), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
