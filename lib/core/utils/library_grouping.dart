import '../models/audiobook.dart';
import 'time_format.dart';

class LibrarySection {
  const LibrarySection({
    required this.title,
    required this.books,
    this.isFallback = false,
  });

  final String? title;
  final List<BookWithDetails> books;
  final bool isFallback;
}

final RegExp _leadingNumberRegex = RegExp(r'(\d+(?:\.\d+)?)');

double? _parseSeriesOrder(String? seriesIndex) {
  if (seriesIndex == null) return null;
  final match = _leadingNumberRegex.firstMatch(seriesIndex);
  if (match == null) return null;
  return double.tryParse(match.group(1)!);
}

int _compareBooksInGroup(
  BookWithDetails a,
  BookWithDetails b, {
  required bool bySeriesFirst,
}) {
  if (bySeriesFirst) {
    final sA = a.book.seriesName?.trim() ?? '';
    final sB = b.book.seriesName?.trim() ?? '';
    if (sA.isEmpty != sB.isEmpty) {
      return sA.isEmpty ? 1 : -1;
    }
    final seriesCmp = naturalCompare(sA, sB);
    if (seriesCmp != 0) return seriesCmp;
  }

  final nA = _parseSeriesOrder(a.book.seriesIndex);
  final nB = _parseSeriesOrder(b.book.seriesIndex);
  if (nA != null && nB != null) {
    final numCmp = nA.compareTo(nB);
    if (numCmp != 0) return numCmp;
  } else if (nA != null || nB != null) {
    return nA != null ? -1 : 1;
  }

  final idxCmp = naturalCompare(
    a.book.seriesIndex ?? '',
    b.book.seriesIndex ?? '',
  );
  if (idxCmp != 0) return idxCmp;

  return naturalCompare(a.book.displayTitle, b.book.displayTitle);
}

String _preferDisplayCase(String current, String candidate) {
  final curHasUpper = current != current.toLowerCase();
  final candHasUpper = candidate != candidate.toLowerCase();
  if (!curHasUpper && candHasUpper) return candidate;
  if (curHasUpper && !candHasUpper) return current;
  // Deterministic tie-breaker independent of input order.
  return candidate.compareTo(current) < 0 ? candidate : current;
}

/// Groups [books] into ordered [LibrarySection]s for [groupBy].
///
/// When [groupSingleBooks] is `true`, any named group containing only a single
/// book is merged with unassigned books into a single bottom `Single Books`
/// section while keeping each book's own series/author/narrator metadata.
List<LibrarySection> groupLibraryBooks(
  List<BookWithDetails> books,
  LibraryGroupBy groupBy, {
  bool groupSingleBooks = false,
}) {
  if (groupBy == LibraryGroupBy.none) {
    return [LibrarySection(title: null, books: books)];
  }

  final (fallbackLabel, bySeriesFirst, extractKey) = switch (groupBy) {
    LibraryGroupBy.series => (
        'Standalone',
        false,
        (Book b) => b.seriesName,
      ),
    LibraryGroupBy.author => (
        'Unknown Author',
        true,
        (Book b) => b.author,
      ),
    LibraryGroupBy.narrator => (
        'Unknown Narrator',
        true,
        (Book b) => b.narrator,
      ),
    LibraryGroupBy.none => ('', false, (Book _) => null),
  };

  final buckets = <String, List<BookWithDetails>>{};
  final displayNames = <String, String>{};
  final fallbackBooks = <BookWithDetails>[];

  for (final item in books) {
    final raw = extractKey(item.book)?.trim() ?? '';
    if (raw.isEmpty) {
      fallbackBooks.add(item);
      continue;
    }
    final norm = raw.toLowerCase();
    final prevName = displayNames[norm];
    displayNames[norm] =
        prevName == null ? raw : _preferDisplayCase(prevName, raw);
    buckets.putIfAbsent(norm, () => []).add(item);
  }

  var hasMergedSingles = false;
  if (groupSingleBooks) {
    final singleKeys = [
      for (final entry in buckets.entries)
        if (entry.value.length == 1) entry.key,
    ];
    for (final key in singleKeys) {
      final removed = buckets.remove(key)!;
      fallbackBooks.addAll(removed);
      hasMergedSingles = true;
    }
  }

  final sortedKeys = buckets.keys.toList()
    ..sort((a, b) => naturalCompare(displayNames[a]!, displayNames[b]!));

  final sections = <LibrarySection>[
    for (final key in sortedKeys)
      LibrarySection(
        title: displayNames[key]!,
        books: List<BookWithDetails>.of(buckets[key]!)
          ..sort((a, b) => _compareBooksInGroup(a, b, bySeriesFirst: bySeriesFirst)),
      ),
  ];

  if (fallbackBooks.isNotEmpty) {
    if (hasMergedSingles) {
      fallbackBooks.sort(
        (a, b) => naturalCompare(a.book.displayTitle, b.book.displayTitle),
      );
    } else {
      fallbackBooks.sort(
        (a, b) => _compareBooksInGroup(a, b, bySeriesFirst: true),
      );
    }
    sections.add(
      LibrarySection(
        title: hasMergedSingles ? 'Single Books' : fallbackLabel,
        books: fallbackBooks,
        isFallback: true,
      ),
    );
  }

  return sections;
}
