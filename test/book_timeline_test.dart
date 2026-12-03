import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/player/book_timeline.dart';

void main() {
  group('BookTimeline (multi-file)', () {
    final chapters = [
      const Chapter(
        id: 'c1',
        bookId: 'b1',
        indexNum: 0,
        title: 'Chapter 1',
        filePath: '/books/01.mp3',
        startOffsetMs: 0,
        durationMs: 60000,
      ),
      const Chapter(
        id: 'c2',
        bookId: 'b1',
        indexNum: 1,
        title: 'Chapter 2',
        filePath: '/books/02.mp3',
        startOffsetMs: 0,
        durationMs: 90000,
      ),
    ];

    final timeline = BookTimeline(chapters);

    test('computes total duration and global mapping', () {
      expect(timeline.isSingleFile, isFalse);
      expect(timeline.totalDurationMs, 150000);
      expect(timeline.toGlobalMs(1, 10000), 70000);
    });

    test('skips backward across chapter boundaries', () {
      // 5s into chapter 2 (global 65s), skip back 15s -> 50s in chapter 1
      final target = timeline.skipBy(65000, -15);
      expect(target.chapterIndex, 0);
      expect(target.positionInChapterMs, 50000);
      expect(target.globalPositionMs, 50000);
    });

    test('clamps skip at start and end of book', () {
      final start = timeline.skipBy(5000, -15);
      expect(start.globalPositionMs, 0);
      expect(start.chapterIndex, 0);

      final end = timeline.skipBy(145000, 15);
      expect(end.globalPositionMs, 150000);
      expect(end.chapterIndex, 1);
    });
  });

  group('BookTimeline (single-file m4b)', () {
    final chapters = [
      const Chapter(
        id: 'c1',
        bookId: 'b2',
        indexNum: 0,
        title: 'Prologue',
        filePath: '/books/dune.m4b',
        startOffsetMs: 0,
        durationMs: 45000,
      ),
      const Chapter(
        id: 'c2',
        bookId: 'b2',
        indexNum: 1,
        title: 'Part 1',
        filePath: '/books/dune.m4b',
        startOffsetMs: 45000,
        durationMs: 75000,
      ),
    ];

    final timeline = BookTimeline(chapters);

    test('maps file offsets across single-file chapters', () {
      expect(timeline.isSingleFile, isTrue);
      expect(timeline.totalDurationMs, 120000);

      final target = timeline.skipBy(50000, -15);
      expect(target.chapterIndex, 0);
      expect(target.positionInChapterMs, 35000);
      expect(target.fileSeekPositionMs, 35000);
    });
  });
}
