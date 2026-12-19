import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/ui/theme/vellum_theme.dart';
import 'package:vellum/ui/widgets/batch_edit_books_dialog.dart';

Book _book(
  String title, {
  String author = 'Frank Herbert',
  String? narrator,
  String? cover,
}) =>
    Book(
      id: title,
      rootId: 'r',
      rawAlbum: title,
      displayTitle: title,
      author: author,
      narrator: narrator,
      seriesName: 'Dune',
      folderPath: '/$title',
      coverPath: cover,
      totalDurationMs: 1000,
      formatKind: AudiobookFormat.multiFile,
      contentHash: title,
      addedAtMs: 0,
    );

final _books = [
  _book('Dune #1', narrator: 'Scott Brick', cover: '/a.jpg'),
  _book('Dune Messiah', narrator: 'Simon Vance', cover: '/b.jpg'),
  _book('Children of Dune'),
];

void main() {
  late Future<BatchEditDialogResult?> result;

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVellumTheme('amber'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showDialog<BatchEditDialogResult>(
              context: context,
              builder: (_) => BatchEditBooksDialog(
                books: _books,
                onPickCover: () async => null,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);
  Finder inField(String label, String tooltip) => find.descendant(
        of: field(label),
        matching: find.byTooltip(tooltip),
      );
  bool canSave(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;
  Future<BatchEditDialogResult> save(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    return (await result)!;
  }

  testWidgets('only edited fields are saved, and undo drops an edit', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Multiple values'), findsOneWidget);
    expect(canSave(tester), isFalse);

    await tester.enterText(field('Series'), 'Other');
    await tester.pump();
    expect(canSave(tester), isTrue);
    await tester.tap(inField('Series', 'Undo'));
    await tester.pump();
    expect(find.text('Dune'), findsOneWidget);
    expect(canSave(tester), isFalse);

    await tester.enterText(field('Author'), 'F. Herbert');
    await tester.pump();
    final saved = await save(tester);
    expect(saved.updateAuthor, isTrue);
    expect(saved.author, 'F. Herbert');
    expect(saved.updateNarrator, isFalse);
    expect(saved.updateSeriesName, isFalse);
    expect(saved.updateCover, isFalse);
    expect(saved.seriesIndicesByBookId, isNull);
  });

  testWidgets('shared and differing values can both be removed', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(field('Author'), '');
    await tester.tap(inField('Narrator', 'Remove from all books'));
    await tester.tap(find.byTooltip('Remove all covers'));
    await tester.pump();
    expect(find.text('Will be removed'), findsNWidgets(2));
    expect(find.text('Add cover'), findsOneWidget);

    final saved = await save(tester);
    expect((saved.updateAuthor, saved.author), (true, ''));
    expect((saved.updateNarrator, saved.narrator), (true, ''));
    expect((saved.updateCover, saved.coverPath), (true, null));
    expect(saved.updateSeriesName, isFalse);
  });

  testWidgets('undo brings back differing values and covers', (tester) async {
    await open(tester);
    await tester.tap(inField('Narrator', 'Remove from all books'));
    await tester.tap(find.byTooltip('Remove all covers'));
    await tester.pump();
    await tester.tap(inField('Narrator', 'Undo'));
    await tester.tap(find.byTooltip('Undo cover change'));
    await tester.pump();
    expect(find.text('Multiple values'), findsOneWidget);
    expect(find.text('Multiple covers'), findsOneWidget);
    expect(canSave(tester), isFalse);
  });

  testWidgets('one selected book opens the single-book editor', (tester) async {
    Future<void> openWith(List<Book> books) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: MaterialApp(
            theme: buildVellumTheme('amber'),
            home: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => runBatchEditFlow(context, ref, books),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    await openWith(_books);
    final author = tester.getRect(field('Author'));
    final narrator = tester.getRect(field('Narrator'));

    await openWith([_books.first]);
    expect(find.text('Edit Book Info'), findsOneWidget);
    final singleAuthor = tester.getRect(field('Author'));
    final singleNarrator = tester.getRect(field('Narrator'));
    expect(singleAuthor.left, author.left);
    expect(singleAuthor.size, author.size);
    expect(singleNarrator.top - singleAuthor.top, narrator.top - author.top);
    final title = tester.getRect(field('Title'));
    expect(title.top, greaterThan(singleNarrator.bottom));
    expect(title.width, greaterThan(singleAuthor.width));
  });

  testWidgets('dragging a book changes its number', (tester) async {
    await open(tester);
    await tester.tap(find.text('Number in order'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '5');
    final handle = find.byIcon(Icons.drag_handle_rounded).last;
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await drag.up();
    await tester.pumpAndSettle();
    final saved = await save(tester);
    expect(saved.seriesIndicesByBookId, {
      'Children of Dune': '5',
      'Dune #1': '6',
      'Dune Messiah': '7',
    });
    expect(saved.updateSeriesName, isFalse);
  });
}
