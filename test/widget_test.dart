import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/player/vellum_audio_handler.dart';
import 'package:vellum/state/vellum_providers.dart';
import 'package:vellum/ui/screens/book_detail_screen.dart';
import 'package:vellum/ui/screens/library_screen.dart';
import 'package:vellum/ui/screens/now_playing_screen.dart';
import 'package:vellum/ui/screens/settings_screen.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';
import 'package:vellum/ui/widgets/mini_player_bar.dart';
import 'package:vellum/ui/widgets/play_pause_button.dart';
import 'package:vellum/ui/widgets/skip_arrow_icon.dart';

class _FakeAudioHandler extends Fake implements VellumAudioHandler {
  final List<int> skippedSeconds = [];
  int prevCount = 0;
  int nextCount = 0;
  int playCount = 0;
  int pauseCount = 0;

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
  Future<void> jumpToPreviousChapter() async {
    prevCount++;
  }

  @override
  Future<void> jumpToNextChapter() async {
    nextCount++;
  }
}

class _TestSettingsNotifier extends SettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings();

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
    expect(find.text('Choose Cover'), findsOneWidget);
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
    expect(find.byIcon(Icons.view_agenda_outlined), findsOneWidget);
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
}
