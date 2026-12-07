import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/utils/title_cleaner.dart';

void main() {
  group('parseBookTitle', () {
    test('extracts HP01 prefix non-destructively', () {
      const raw = "HP01: Harry Potter And The Philosopher's Stone";
      final parsed = parseBookTitle(raw);
      expect(parsed.rawAlbum, raw);
      expect(parsed.displayTitle, "Harry Potter And The Philosopher's Stone");
      expect(parsed.seriesName, 'HP');
      expect(parsed.seriesIndex, '1');
    });

    test('handles Book prefix and bracketed index', () {
      final b = parseBookTitle('Book 02 - The Two Towers');
      expect(b.displayTitle, 'The Two Towers');
      expect(b.seriesName, isNull);
      expect(b.seriesIndex, '2');

      final br = parseBookTitle('[03] Dune Messiah');
      expect(br.displayTitle, 'Dune Messiah');
      expect(br.seriesIndex, '3');
    });

    test('preserves normal numeric titles like 2001: A Space Odyssey', () {
      final parsed = parseBookTitle('2001: A Space Odyssey');
      expect(parsed.displayTitle, '2001: A Space Odyssey');
      expect(parsed.seriesIndex, isNull);
    });

    test('can disable cleaning while preserving rawAlbum', () {
      const raw = "HP01: Harry Potter And The Philosopher's Stone";
      final parsed = parseBookTitle(raw, cleanPrefixes: false);
      expect(parsed.displayTitle, raw);
      expect(parsed.seriesName, isNull);
    });
  });

  group('cleanChapterTitle', () {
    test('trims common Chapter / Ch / Chap prefixes and separators', () {
      expect(cleanChapterTitle('Chapter 24: Occlumency'), 'Occlumency');
      expect(
        cleanChapterTitle('Chapter 01 - The Boy Who Lived'),
        'The Boy Who Lived',
      );
      expect(cleanChapterTitle('Ch 24: Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('Ch. 24 – Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('Ch24:Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('Chap. 04 — The Goblet'), 'The Goblet');
      expect(cleanChapterTitle('Chapter 24/38 - Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('Chapter 24 of 38: Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('Chapter 24 Occlumency'), 'Occlumency');
    });

    test('trims Roman numerals, number words, disc/track, and bare numbers', () {
      expect(cleanChapterTitle('Chapter IV: The Vow'), 'The Vow');
      expect(cleanChapterTitle('Chapter One: The Minister'), 'The Minister');
      expect(
        cleanChapterTitle('Chapter Twenty-Four - Occlumency'),
        'Occlumency',
      );
      expect(cleanChapterTitle('01 - The Boy Who Lived'), 'The Boy Who Lived');
      expect(cleanChapterTitle('01. The Boy Who Lived'), 'The Boy Who Lived');
      expect(cleanChapterTitle('[03] Dune Messiah'), 'Dune Messiah');
      expect(cleanChapterTitle('(24) Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('#24 - Occlumency'), 'Occlumency');
      expect(cleanChapterTitle('1-04 - Occlumency'), 'Occlumency');
      expect(
        cleanChapterTitle('Disc 1 - Track 03 - Chapter 3: Occlumency'),
        'Occlumency',
      );
      expect(cleanChapterTitle('CD2 - 04 - Occlumency'), 'Occlumency');
      expect(
        cleanChapterTitle('Part 1 - Chapter 24: Occlumency'),
        'Occlumency',
      );
      expect(cleanChapterTitle('Section 03: Occlumency'), 'Occlumency');
    });

    test('strips repeated book or raw album prefix when present', () {
      expect(
        cleanChapterTitle(
          'HP01: Harry Potter - Chapter 24: Occlumency',
          bookTitle: 'Harry Potter',
          rawAlbum: 'HP01: Harry Potter',
        ),
        'Occlumency',
      );
      expect(
        cleanChapterTitle(
          'The Hobbit - 01 - An Unexpected Party',
          bookTitle: 'The Hobbit',
        ),
        'An Unexpected Party',
      );
    });

    test('preserves titles with no subtitle and avoids false positives', () {
      expect(cleanChapterTitle('Chapter 24'), 'Chapter 24');
      expect(cleanChapterTitle('Chapter 24 of 38'), 'Chapter 24 of 38');
      expect(cleanChapterTitle('Chapter One'), 'Chapter One');
      expect(cleanChapterTitle('Prologue'), 'Prologue');
      expect(
        cleanChapterTitle('Prologue: The Boy Who Lived'),
        'Prologue: The Boy Who Lived',
      );
      expect(
        cleanChapterTitle('2001: A Space Odyssey'),
        '2001: A Space Odyssey',
      );
      expect(cleanChapterTitle('12 Angry Men'), '12 Angry Men');
      expect(
        cleanChapterTitle('Chapter In Which Something Happens'),
        'Chapter In Which Something Happens',
      );
      expect(cleanChapterTitle('Part of the Plan'), 'Part of the Plan');
    });
  });

  group('formatChapterBadgeTitle', () {
    test('formats mini player and now playing chapter markers cleanly', () {
      expect(
        formatChapterBadgeTitle(
          chapterIndex: 23,
          rawTitle: 'Chapter 24: Occlumency',
        ),
        'Ch 24 • Occlumency',
      );
      expect(
        formatChapterBadgeTitle(
          chapterIndex: 23,
          rawTitle: 'Chapter 24: Occlumency',
          totalChapters: 38,
        ),
        'Ch 24/38 • Occlumency',
      );
      expect(
        formatChapterBadgeTitle(
          chapterIndex: 23,
          rawTitle: 'Chapter 24',
          totalChapters: 38,
        ),
        'Ch 24/38',
      );
      expect(
        formatChapterBadgeTitle(
          chapterIndex: 23,
          rawTitle: 'Chapter 24',
        ),
        'Ch 24',
      );
      expect(
        formatChapterBadgeTitle(
          chapterIndex: 23,
          rawTitle: 'Chapter 24 of 38',
          totalChapters: 38,
        ),
        'Ch 24/38',
      );
    });
  });

  group('title_cleaner safety regressions', () {
    test('preserves Apollo 13, 3.14, and mismatched bracket prefixes', () {
      final apollo = parseBookTitle('Apollo 13: The Lost Moon');
      expect(apollo.displayTitle, 'Apollo 13: The Lost Moon');
      expect(apollo.seriesName, isNull);
      expect(apollo.seriesIndex, isNull);

      expect(cleanChapterTitle('3.14 - Pi'), '3.14 - Pi');
      expect(cleanChapterTitle('[01) Chapter Name'), '[01) Chapter Name');
    });
  });
}
