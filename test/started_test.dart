import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/models/audiobook.dart';

BookWithDetails _at(int positionMs, {int totalMs = 60000, bool done = false}) =>
    BookWithDetails(
      book: Book(
        id: 'b',
        rootId: 'r',
        rawAlbum: 'Dune',
        displayTitle: 'Dune',
        folderPath: '/dune',
        totalDurationMs: totalMs,
        formatKind: AudiobookFormat.multiFile,
        contentHash: 'h',
        addedAtMs: 0,
      ),
      chapters: const [],
      playbackState: PlaybackStateRecord(
        bookId: 'b',
        currentChapterId: 'c',
        positionInChapterMs: positionMs,
        globalPositionMs: positionMs,
        lastPlayedAtMs: 1,
        isFinished: done,
      ),
    );

void main() {
  test('the first five seconds count as not started', () {
    final book = _at(5000);
    expect(book.hasStarted, isFalse);
    expect(book.progressFraction, 0);
    expect(book.remainingMs, 60000);
    // The real spot is still there to resume from.
    expect(book.globalPositionMs, 5000);
  });

  test('progress shows once past five seconds', () {
    final book = _at(6000);
    expect(book.hasStarted, isTrue);
    expect(book.progressFraction, 0.1);
    expect(book.remainingMs, 54000);
  });

  test('a very short finished book stays finished', () {
    final book = _at(4000, totalMs: 4000, done: true);
    expect(book.hasStarted, isTrue);
    expect(book.progressFraction, 1);
    expect(book.remainingMs, 0);
  });
}
