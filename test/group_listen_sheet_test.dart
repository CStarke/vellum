import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/group_listen/group_listen_controller.dart';
import 'package:vellum/features/group_listen/sync_protocol.dart';
import 'package:vellum/features/player/vellum_audio_handler.dart';
import 'package:vellum/state/vellum_providers.dart';
import 'package:vellum/ui/theme/library_card_border.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';
import 'package:vellum/ui/widgets/group_listen_sheet.dart';

class _FakeController extends Fake implements GroupListenController {
  final joined = <String>[];

  @override
  Future<bool> joinRoom({required String inviteInput}) async {
    joined.add(inviteInput);
    return true;
  }
}

class _FakeSettings extends SettingsNotifier {
  final saved = <String>[];

  @override
  Future<AppSettings> build() async => const AppSettings();

  @override
  Future<void> updateSettings(AppSettings updated) async {
    state = AsyncData(updated);
    saved.add(updated.listenerName);
  }
}

class _FakeBooks extends BooksNotifier {
  _FakeBooks(this.books);

  final List<BookWithDetails> books;

  @override
  Future<List<BookWithDetails>> build() async => books;
}

BookWithDetails _book(String id, String title) => BookWithDetails(
      book: Book(
        id: id,
        rootId: 'r',
        rawAlbum: title,
        displayTitle: title,
        folderPath: '/$id',
        totalDurationMs: 3600000,
        formatKind: AudiobookFormat.multiFile,
        contentHash: id,
        addedAtMs: 0,
      ),
      chapters: [
        Chapter(
          id: '$id-1',
          bookId: id,
          title: 'One',
          filePath: '/$id.mp3',
          indexNum: 0,
          startOffsetMs: 0,
          durationMs: 3600000,
        ),
      ],
    );

void main() {
  late _FakeController controller;
  late _FakeSettings settings;

  Future<void> open(
    WidgetTester tester, {
    String? invite,
    GroupListenState state = const GroupListenState(),
    List<BookWithDetails> books = const [],
  }) async {
    controller = _FakeController();
    settings = _FakeSettings();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groupListenControllerProvider.overrideWithValue(controller),
          groupListenStateProvider.overrideWith((ref) => Stream.value(state)),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(const ActivePlaybackSnapshot()),
          ),
          booksProvider.overrideWith(() => _FakeBooks(books)),
          settingsProvider.overrideWith(() => settings),
        ],
        child: MaterialApp(
          theme: buildVellumTheme('amber'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showGroupListenSheet(context, initialInvite: invite),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('code box tidies input and the name is saved before joining', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).first, ' Alex ');
    await tester.enterText(find.byType(TextField).last, 'k7m-2 qxzz');
    expect(find.text('K7M2QX'), findsOneWidget);
    await tester.tap(find.byTooltip('Join'));
    await tester.pumpAndSettle();
    expect(settings.saved, ['Alex']);
    expect(controller.joined, ['K7M2QX']);
  });

  testWidgets('selecting a text box does not change its size', (tester) async {
    await open(tester);
    final box = find.byType(TextField).last;
    final before = tester.getRect(box);
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(tester.getRect(box), before);

    final theme = buildVellumTheme('amber').inputDecorationTheme;
    final resting = theme.enabledBorder! as LibraryCardBorder;
    final focused = theme.focusedBorder! as LibraryCardBorder;
    expect(focused.borderSide, resting.borderSide);
    expect(resting.highlight, BorderSide.none);
    expect(focused.highlight.width, 1.5);
  });

  testWidgets('a name being typed is kept when the sheet is dismissed', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'Sam');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Join'), findsNothing);
    expect(settings.saved, ['Sam']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tapped link fills in its code and keeps its relay', (
    tester,
  ) async {
    const link = 'vellum://listen?room=ABC234&relay=wss://other.example.com';
    await open(tester, invite: link);
    expect(find.text('ABC234'), findsOneWidget);
    await tester.tap(find.byTooltip('Join'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'XYZ789');
    await tester.tap(find.byTooltip('Join'));
    await tester.pumpAndSettle();
    expect(controller.joined, [link, 'XYZ789']);
    expect(settings.saved, isEmpty);
  });

  GroupListenState inRoom(String? matched) => GroupListenState(
        status: GroupListenStatus.connected,
        roomCode: 'K7M2QX',
        matchedBookId: matched,
        roomState: const RoomPlaybackState(
          seq: 1,
          bookTitle: 'Dune',
          totalDurationMs: 3600000,
          playing: true,
          globalPositionMs: 0,
          speed: 1,
          serverTimeMs: 0,
        ),
      );

  testWidgets('the book line only appears when the match is in doubt', (
    tester,
  ) async {
    final dune = _book('a', 'Dune');
    await open(tester, state: inRoom('a'), books: [dune, _book('b', 'Emma')]);
    expect(find.text('Change'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await open(tester, state: inRoom('a'), books: [dune, _book('c', 'Dune')]);
    expect(find.text('Change'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await open(tester, state: inRoom(null), books: [_book('b', 'Emma')]);
    expect(find.text('No match for "Dune"'), findsOneWidget);
    expect(find.text('Pick book'), findsOneWidget);
  });

  testWidgets('copy puts just the code on the clipboard', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await open(tester, state: inRoom('a'), books: [_book('a', 'Dune')]);
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump(const Duration(seconds: 3));
    expect(copied, 'K7M2QX');
  });
}
