import 'dart:io';

import 'package:audio_service/audio_service.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/library_grouping.dart';
import '../../core/utils/time_format.dart';
import 'cover_uri_signer.dart';

/// Builds [MediaItem] art URIs for notification, lockscreen, and Android Auto.
///
/// On Android, browse list items are rendered in the separate Android Auto
/// process and must use our read-only [CoverArtProvider] `content://` URI
/// instead of a private `file://` path.
Uri? resolveCoverArtUri(String? coverPath, {bool? useAndroidProvider}) {
  final trimmed = coverPath?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final useContent = useAndroidProvider ?? Platform.isAndroid;
  if (!useContent) {
    return Uri.file(trimmed);
  }
  // CoverArtProvider only serves paths carrying a valid signature.
  final sig = CoverUriSigner.sign(trimmed);
  return Uri(
    scheme: 'content',
    host: 'dev.vellum.vellum.covers',
    path: '/cover',
    queryParameters: <String, String>{'path': trimmed, 'sig': ?sig},
  );
}

/// Pure Android Auto `MediaBrowserService` browse tree and search builder.
class AndroidAutoLibrary {
  AndroidAutoLibrary({
    Uri? Function(String? coverPath)? artUriResolver,
  }) : _artUriResolver = artUriResolver ?? resolveCoverArtUri;

  static const String rootId = AudioService.browsableRootId;
  static const String recentId = AudioService.recentRootId;
  static const String continueTabId = 'vellum://tab/continue';
  static const String booksTabId = 'vellum://tab/books';
  static const String seriesTabId = 'vellum://tab/series';
  static const String authorsTabId = 'vellum://tab/authors';

  static const String seriesPrefix = 'vellum://series/';
  static const String authorPrefix = 'vellum://author/';
  static const String bookPrefix = 'vellum://book/';

  final Uri? Function(String? coverPath) _artUriResolver;

  static String bookMediaId(String bookId) =>
      '$bookPrefix${Uri.encodeComponent(bookId)}';

  static String? parseBookId(String mediaId) {
    if (!mediaId.startsWith(bookPrefix)) return null;
    final encoded = mediaId.substring(bookPrefix.length);
    if (encoded.isEmpty) return null;
    try {
      return Uri.decodeComponent(encoded);
    } catch (_) {
      return encoded;
    }
  }

  static String _groupMediaId(String prefix, String title) =>
      '$prefix${Uri.encodeComponent(title)}';

  static String? _parseGroupTitle(String mediaId, String prefix) {
    if (!mediaId.startsWith(prefix)) return null;
    final encoded = mediaId.substring(prefix.length);
    try {
      return Uri.decodeComponent(encoded);
    } catch (_) {
      return encoded;
    }
  }

  List<MediaItem> getChildren(
    List<BookWithDetails> allBooks,
    String parentMediaId,
  ) {
    final books = allBooks.where((b) => b.chapters.isNotEmpty).toList();

    switch (parentMediaId) {
      case rootId:
        return _rootTabs();
      case recentId:
        final recent = _pickRecentBook(books);
        return recent == null ? const [] : [_bookToMediaItem(recent)];
      case continueTabId:
        return _continueBooks(books).map(_bookToMediaItem).toList();
      case booksTabId:
        return _sortedAllBooks(books).map(_bookToMediaItem).toList();
      case seriesTabId:
        return _groupFolders(books, LibraryGroupBy.series, seriesPrefix);
      case authorsTabId:
        return _groupFolders(books, LibraryGroupBy.author, authorPrefix);
    }

    if (parentMediaId.startsWith(seriesPrefix)) {
      return _booksInGroup(
        books,
        LibraryGroupBy.series,
        seriesPrefix,
        parentMediaId,
      );
    }
    if (parentMediaId.startsWith(authorPrefix)) {
      return _booksInGroup(
        books,
        LibraryGroupBy.author,
        authorPrefix,
        parentMediaId,
      );
    }

    return const [];
  }

  MediaItem? getMediaItem(List<BookWithDetails> allBooks, String mediaId) {
    final books = allBooks.where((b) => b.chapters.isNotEmpty).toList();
    for (final tab in _rootTabs()) {
      if (tab.id == mediaId) return tab;
    }

    final bookId = parseBookId(mediaId);
    if (bookId != null) {
      for (final details in books) {
        if (details.book.id == bookId) {
          return _bookToMediaItem(details);
        }
      }
      return null;
    }

    if (mediaId.startsWith(seriesPrefix)) {
      for (final folder
          in _groupFolders(books, LibraryGroupBy.series, seriesPrefix)) {
        if (folder.id == mediaId) return folder;
      }
    }
    if (mediaId.startsWith(authorPrefix)) {
      for (final folder
          in _groupFolders(books, LibraryGroupBy.author, authorPrefix)) {
        if (folder.id == mediaId) return folder;
      }
    }
    return null;
  }

  List<MediaItem> search(List<BookWithDetails> allBooks, String query) {
    return _searchMatches(allBooks, query).map(_bookToMediaItem).toList();
  }

  BookWithDetails? findBestBookForSearch(
    List<BookWithDetails> allBooks,
    String query,
  ) {
    final playable = allBooks.where((b) => b.chapters.isNotEmpty).toList();
    if (playable.isEmpty) return null;
    if (query.trim().isEmpty) {
      return _pickRecentBook(playable);
    }
    final matches = _searchMatches(playable, query);
    return matches.isEmpty ? null : matches.first;
  }

  List<MediaItem> _rootTabs() => const [
        MediaItem(
          id: continueTabId,
          title: 'Continue',
          playable: false,
          extras: <String, dynamic>{
            AndroidContentStyle.browsableHintKey:
                AndroidContentStyle.listItemHintValue,
            AndroidContentStyle.playableHintKey:
                AndroidContentStyle.listItemHintValue,
          },
        ),
        MediaItem(
          id: booksTabId,
          title: 'Books',
          playable: false,
          extras: <String, dynamic>{
            AndroidContentStyle.browsableHintKey:
                AndroidContentStyle.listItemHintValue,
            AndroidContentStyle.playableHintKey:
                AndroidContentStyle.listItemHintValue,
          },
        ),
        MediaItem(
          id: seriesTabId,
          title: 'Series',
          playable: false,
          extras: <String, dynamic>{
            AndroidContentStyle.browsableHintKey:
                AndroidContentStyle.listItemHintValue,
            AndroidContentStyle.playableHintKey:
                AndroidContentStyle.listItemHintValue,
          },
        ),
        MediaItem(
          id: authorsTabId,
          title: 'Authors',
          playable: false,
          extras: <String, dynamic>{
            AndroidContentStyle.browsableHintKey:
                AndroidContentStyle.listItemHintValue,
            AndroidContentStyle.playableHintKey:
                AndroidContentStyle.listItemHintValue,
          },
        ),
      ];

  BookWithDetails? _pickRecentBook(List<BookWithDetails> books) {
    if (books.isEmpty) return null;
    final inProgress = books
        .where(
          (b) =>
              b.playbackState != null &&
              b.playbackState!.lastPlayedAtMs > 0 &&
              !b.playbackState!.isFinished,
        )
        .toList()
      ..sort(
        (a, b) => b.playbackState!.lastPlayedAtMs
            .compareTo(a.playbackState!.lastPlayedAtMs),
      );
    if (inProgress.isNotEmpty) return inProgress.first;

    final played = books
        .where(
          (b) => b.playbackState != null && b.playbackState!.lastPlayedAtMs > 0,
        )
        .toList()
      ..sort(
        (a, b) => b.playbackState!.lastPlayedAtMs
            .compareTo(a.playbackState!.lastPlayedAtMs),
      );
    if (played.isNotEmpty) return played.first;

    return _sortedAllBooks(books).first;
  }

  List<BookWithDetails> _continueBooks(List<BookWithDetails> books) {
    final inProgress = books
        .where(
          (b) =>
              b.playbackState != null &&
              b.playbackState!.lastPlayedAtMs > 0 &&
              !b.playbackState!.isFinished,
        )
        .toList()
      ..sort(
        (a, b) => b.playbackState!.lastPlayedAtMs
            .compareTo(a.playbackState!.lastPlayedAtMs),
      );
    if (inProgress.isNotEmpty) return inProgress;

    final byAdded = List<BookWithDetails>.of(books)
      ..sort((a, b) => b.book.addedAtMs.compareTo(a.book.addedAtMs));
    return byAdded.take(15).toList();
  }

  List<BookWithDetails> _sortedAllBooks(List<BookWithDetails> books) {
    final sorted = List<BookWithDetails>.of(books)
      ..sort((a, b) => naturalCompare(a.book.displayTitle, b.book.displayTitle));
    return sorted;
  }

  List<MediaItem> _groupFolders(
    List<BookWithDetails> books,
    LibraryGroupBy groupBy,
    String prefix,
  ) {
    final sections = groupLibraryBooks(books, groupBy);
    return [
      for (final section in sections)
        MediaItem(
          id: _groupMediaId(prefix, section.title ?? ''),
          title: section.title ?? '',
          displaySubtitle:
              '${section.books.length} ${section.books.length == 1 ? 'book' : 'books'}',
          artUri: _firstCoverInSection(section),
          playable: false,
        ),
    ];
  }

  Uri? _firstCoverInSection(LibrarySection section) {
    for (final details in section.books) {
      final uri = _artUriResolver(details.book.coverPath);
      if (uri != null) return uri;
    }
    return null;
  }

  List<MediaItem> _booksInGroup(
    List<BookWithDetails> books,
    LibraryGroupBy groupBy,
    String prefix,
    String parentMediaId,
  ) {
    final targetTitle = _parseGroupTitle(parentMediaId, prefix);
    if (targetTitle == null) return const [];
    final sections = groupLibraryBooks(books, groupBy);
    for (final section in sections) {
      if ((section.title ?? '') == targetTitle) {
        return section.books.map(_bookToMediaItem).toList();
      }
    }
    return const [];
  }

  List<BookWithDetails> _searchMatches(
    List<BookWithDetails> allBooks,
    String query,
  ) {
    final books = allBooks.where((b) => b.chapters.isNotEmpty).toList();
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) {
      return _continueBooks(books).take(15).toList();
    }

    final tokens =
        trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final scored = <({int score, BookWithDetails book})>[];

    for (final details in books) {
      final b = details.book;
      final title = b.displayTitle.toLowerCase();
      final series = (b.seriesName ?? '').toLowerCase();
      final author = (b.author ?? '').toLowerCase();
      final narrator = (b.narrator ?? '').toLowerCase();
      final haystack = '$title ${b.rawAlbum.toLowerCase()} $series $author $narrator';

      final matchesAll = tokens.every(haystack.contains);
      if (!matchesAll) continue;

      final int score;
      if (title == trimmed) {
        score = 0;
      } else if (title.startsWith(trimmed)) {
        score = 1;
      } else if (title.contains(trimmed)) {
        score = 2;
      } else if (series.contains(trimmed) || author.contains(trimmed)) {
        score = 3;
      } else {
        score = 4;
      }
      scored.add((score: score, book: details));
    }

    scored.sort((a, b) {
      final scoreCmp = a.score.compareTo(b.score);
      if (scoreCmp != 0) return scoreCmp;
      return naturalCompare(
        a.book.book.displayTitle,
        b.book.book.displayTitle,
      );
    });
    return scored.map((e) => e.book).toList();
  }

  static String? _seriesLabel(Book book) {
    final name = book.seriesName?.trim();
    if (name == null || name.isEmpty) return null;
    final idx = book.seriesIndex?.trim();
    return (idx != null && idx.isNotEmpty) ? '$name • #$idx' : name;
  }

  MediaItem _bookToMediaItem(BookWithDetails details) {
    final book = details.book;
    final totalMs = details.effectiveTotalDurationMs;
    final progressText = details.globalPositionMs > 0 && totalMs > 0
        ? formatHumanRemaining(details.remainingMs)
        : null;
    final series = _seriesLabel(book);

    return MediaItem(
      id: bookMediaId(book.id),
      title: book.displayTitle,
      album: series ?? book.displayTitle,
      artist: book.creditLine,
      displaySubtitle: book.creditLine,
      displayDescription: progressText,
      duration: totalMs > 0 ? Duration(milliseconds: totalMs) : null,
      artUri: _artUriResolver(book.coverPath),
      playable: true,
    );
  }
}
