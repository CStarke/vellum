import 'dart:math' as math;

enum AudiobookFormat {
  multiFile('multi_file'),
  m4b('m4b'),
  id3Chap('id3_chap'),
  vorbisChap('vorbis_chap'),
  cueSheet('cue_sheet'),
  singleFile('single_file');

  const AudiobookFormat(this.dbValue);

  final String dbValue;

  static AudiobookFormat fromDb(String value) {
    return AudiobookFormat.values.firstWhere(
      (f) => f.dbValue == value,
      orElse: () => AudiobookFormat.singleFile,
    );
  }
}

class LibraryRoot {
  const LibraryRoot({
    required this.id,
    required this.path,
    required this.label,
    this.sourceType = 'local',
    this.lastScannedAtMs,
  });

  final String id;
  final String path;
  final String label;
  final String sourceType;
  final int? lastScannedAtMs;

  Map<String, Object?> toMap() => {
        'id': id,
        'path': path,
        'label': label,
        'source_type': sourceType,
        'last_scanned_at_ms': lastScannedAtMs,
      };

  factory LibraryRoot.fromMap(Map<String, Object?> map) => LibraryRoot(
        id: map['id']! as String,
        path: map['path']! as String,
        label: map['label']! as String,
        sourceType: (map['source_type'] as String?) ?? 'local',
        lastScannedAtMs: map['last_scanned_at_ms'] as int?,
      );
}

class Book {
  const Book({
    required this.id,
    required this.rootId,
    required this.rawAlbum,
    required this.displayTitle,
    this.author,
    this.narrator,
    this.seriesName,
    this.seriesIndex,
    required this.folderPath,
    this.coverPath,
    required this.totalDurationMs,
    required this.formatKind,
    required this.contentHash,
    required this.addedAtMs,
    this.hasCustomMetadata = false,
  });

  final String id;
  final String rootId;
  final String rawAlbum;
  final String displayTitle;
  final String? author;
  final String? narrator;
  final String? seriesName;
  final String? seriesIndex;
  final String folderPath;
  final String? coverPath;
  final int totalDurationMs;
  final AudiobookFormat formatKind;
  final String contentHash;
  final int addedAtMs;
  final bool hasCustomMetadata;

  String get creditLine {
    final parts = <String>[
      if (author != null && author!.trim().isNotEmpty) author!.trim(),
      if (narrator != null &&
          narrator!.trim().isNotEmpty &&
          narrator!.trim().toLowerCase() != author?.trim().toLowerCase())
        'Read by ${narrator!.trim()}',
    ];
    return parts.isEmpty ? 'Unknown Author' : parts.join(' • ');
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'root_id': rootId,
        'raw_album': rawAlbum,
        'display_title': displayTitle,
        'author': author,
        'narrator': narrator,
        'series_name': seriesName,
        'series_index': seriesIndex,
        'folder_path': folderPath,
        'cover_path': coverPath,
        'total_duration_ms': totalDurationMs,
        'format_kind': formatKind.dbValue,
        'content_hash': contentHash,
        'added_at_ms': addedAtMs,
        'has_custom_metadata': hasCustomMetadata ? 1 : 0,
      };

  factory Book.fromMap(Map<String, Object?> map) => Book(
        id: map['id']! as String,
        rootId: map['root_id']! as String,
        rawAlbum: map['raw_album']! as String,
        displayTitle: map['display_title']! as String,
        author: map['author'] as String?,
        narrator: map['narrator'] as String?,
        seriesName: map['series_name'] as String?,
        seriesIndex: map['series_index'] as String?,
        folderPath: map['folder_path']! as String,
        coverPath: map['cover_path'] as String?,
        totalDurationMs: (map['total_duration_ms'] as int?) ?? 0,
        formatKind: AudiobookFormat.fromDb(
          (map['format_kind'] as String?) ?? 'single_file',
        ),
        contentHash: map['content_hash']! as String,
        addedAtMs: (map['added_at_ms'] as int?) ?? 0,
        hasCustomMetadata: ((map['has_custom_metadata'] as int?) ?? 0) == 1,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Book &&
          id == other.id &&
          rootId == other.rootId &&
          rawAlbum == other.rawAlbum &&
          displayTitle == other.displayTitle &&
          author == other.author &&
          narrator == other.narrator &&
          seriesName == other.seriesName &&
          seriesIndex == other.seriesIndex &&
          folderPath == other.folderPath &&
          coverPath == other.coverPath &&
          totalDurationMs == other.totalDurationMs &&
          formatKind == other.formatKind &&
          contentHash == other.contentHash &&
          addedAtMs == other.addedAtMs &&
          hasCustomMetadata == other.hasCustomMetadata;

  @override
  int get hashCode => Object.hash(
        id,
        rootId,
        rawAlbum,
        displayTitle,
        author,
        narrator,
        seriesName,
        seriesIndex,
        folderPath,
        coverPath,
        totalDurationMs,
        formatKind,
        contentHash,
        addedAtMs,
        hasCustomMetadata,
      );
}

/// Selective metadata overrides applied across multiple books in one batch.
class BookMetadataBatchPatch {
  const BookMetadataBatchPatch({
    this.updateAuthor = false,
    this.author,
    this.updateNarrator = false,
    this.narrator,
    this.updateSeriesName = false,
    this.seriesName,
    this.updateCover = false,
    this.coverPathsByBookId = const {},
    this.seriesIndicesByBookId,
  });

  final bool updateAuthor;
  final String? author;
  final bool updateNarrator;
  final String? narrator;
  final bool updateSeriesName;
  final String? seriesName;
  final bool updateCover;
  final Map<String, String?> coverPathsByBookId;
  final Map<String, String>? seriesIndicesByBookId;
}

/// Hand-edited details restored onto one book from a backup.
class RestoredBookMetadata {
  const RestoredBookMetadata({
    required this.bookId,
    required this.displayTitle,
    this.author,
    this.narrator,
    this.seriesName,
    this.seriesIndex,
    this.coverPath,
  });

  final String bookId;
  final String displayTitle;
  final String? author;
  final String? narrator;
  final String? seriesName;
  final String? seriesIndex;
  final String? coverPath;
}

class Chapter {
  const Chapter({
    required this.id,
    required this.bookId,
    required this.indexNum,
    required this.title,
    required this.filePath,
    required this.startOffsetMs,
    required this.durationMs,
    this.trackNum,
    this.discNum,
  });

  final String id;
  final String bookId;
  final int indexNum;
  final String title;
  final String filePath;
  final int startOffsetMs;
  final int durationMs;
  final int? trackNum;
  final int? discNum;

  Map<String, Object?> toMap() => {
        'id': id,
        'book_id': bookId,
        'index_num': indexNum,
        'title': title,
        'file_path': filePath,
        'start_offset_ms': startOffsetMs,
        'duration_ms': durationMs,
        'track_num': trackNum,
        'disc_num': discNum,
      };

  factory Chapter.fromMap(Map<String, Object?> map) => Chapter(
        id: map['id']! as String,
        bookId: map['book_id']! as String,
        indexNum: map['index_num']! as int,
        title: map['title']! as String,
        filePath: map['file_path']! as String,
        startOffsetMs: (map['start_offset_ms'] as int?) ?? 0,
        durationMs: (map['duration_ms'] as int?) ?? 0,
        trackNum: map['track_num'] as int?,
        discNum: map['disc_num'] as int?,
      );
}

const double minPlaybackSpeed = 0.5;
const double maxPlaybackSpeed = 3.0;

/// Clamps [speed] to `[0.5, 3.0]` and snaps to the nearest `0.05x` step.
double normalizePlaybackSpeed(double speed) {
  if (!speed.isFinite) return 1.0;
  final clamped = speed.clamp(minPlaybackSpeed, maxPlaybackSpeed);
  return (clamped * 20).round() / 20.0;
}

/// Formats playback speed cleanly (`1.0x`, `1.25x`, `1.5x`, `0.85x`).
String formatPlaybackSpeed(double speed) {
  final s = normalizePlaybackSpeed(speed);
  final twoDec = s.toStringAsFixed(2);
  final trimmed =
      twoDec.endsWith('0') ? twoDec.substring(0, twoDec.length - 1) : twoDec;
  return '${trimmed}x';
}

class PlaybackStateRecord {
  const PlaybackStateRecord({
    required this.bookId,
    required this.currentChapterId,
    required this.positionInChapterMs,
    required this.globalPositionMs,
    required this.lastPlayedAtMs,
    this.isFinished = false,
    this.playbackSpeed = 1.0,
  });

  final String bookId;
  final String currentChapterId;
  final int positionInChapterMs;
  final int globalPositionMs;
  final int lastPlayedAtMs;
  final bool isFinished;
  final double playbackSpeed;

  Map<String, Object?> toMap() => {
        'book_id': bookId,
        'current_chapter_id': currentChapterId,
        'position_in_chapter_ms': positionInChapterMs,
        'global_position_ms': globalPositionMs,
        'last_played_at_ms': lastPlayedAtMs,
        'is_finished': isFinished ? 1 : 0,
        'playback_speed': playbackSpeed,
      };

  factory PlaybackStateRecord.fromMap(Map<String, Object?> map) =>
      PlaybackStateRecord(
        bookId: map['book_id']! as String,
        currentChapterId: map['current_chapter_id']! as String,
        positionInChapterMs: (map['position_in_chapter_ms'] as int?) ?? 0,
        globalPositionMs: (map['global_position_ms'] as int?) ?? 0,
        lastPlayedAtMs: (map['last_played_at_ms'] as int?) ?? 0,
        isFinished: ((map['is_finished'] as int?) ?? 0) == 1,
        playbackSpeed: normalizePlaybackSpeed(
          ((map['playback_speed'] as num?)?.toDouble()) ?? 1.0,
        ),
      );
}

class Bookmark {
  const Bookmark({
    required this.id,
    required this.bookId,
    required this.chapterId,
    required this.positionInChapterMs,
    required this.globalPositionMs,
    required this.note,
    required this.createdAtMs,
  });

  final String id;
  final String bookId;
  final String chapterId;
  final int positionInChapterMs;
  final int globalPositionMs;
  final String note;
  final int createdAtMs;

  Map<String, Object?> toMap() => {
        'id': id,
        'book_id': bookId,
        'chapter_id': chapterId,
        'position_in_chapter_ms': positionInChapterMs,
        'global_position_ms': globalPositionMs,
        'note': note,
        'created_at_ms': createdAtMs,
      };

  factory Bookmark.fromMap(Map<String, Object?> map) => Bookmark(
        id: map['id']! as String,
        bookId: map['book_id']! as String,
        chapterId: map['chapter_id']! as String,
        positionInChapterMs: (map['position_in_chapter_ms'] as int?) ?? 0,
        globalPositionMs: (map['global_position_ms'] as int?) ?? 0,
        note: (map['note'] as String?) ?? '',
        createdAtMs: (map['created_at_ms'] as int?) ?? 0,
      );
}

enum LibraryGroupBy {
  none('none', 'All'),
  series('series', 'Series'),
  author('author', 'Author'),
  narrator('narrator', 'Narrator');

  const LibraryGroupBy(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static LibraryGroupBy fromDb(String? value) {
    return LibraryGroupBy.values.firstWhere(
      (g) => g.dbValue == value,
      orElse: () => LibraryGroupBy.none,
    );
  }
}

enum LibraryGroupStyle {
  inline('inline'),
  shelf('shelf'),
  stack('stack');

  const LibraryGroupStyle(this.dbValue);

  final String dbValue;

  static LibraryGroupStyle fromDb(String? value) {
    return LibraryGroupStyle.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => LibraryGroupStyle.inline,
    );
  }
}

String normalizeLibraryViewMode(String? value) => switch (value) {
      'list' => 'list',
      'grid3' => 'grid3',
      _ => 'grid',
    };

class AppSettings {
  const AppSettings({
    this.skipBackSeconds = 15,
    this.skipForwardSeconds = 15,
    this.accentPreset = 'amber',
    this.libraryViewMode = 'grid',
    this.cleanAlbumPrefixes = true,
    this.libraryGroupBy = LibraryGroupBy.none,
    this.libraryGroupStyle = LibraryGroupStyle.inline,
    this.groupSingleBooks = false,
    this.listenerName = 'Listener',
  });

  final int skipBackSeconds;
  final int skipForwardSeconds;
  final String accentPreset;
  final String libraryViewMode;
  final bool cleanAlbumPrefixes;
  final LibraryGroupBy libraryGroupBy;
  final LibraryGroupStyle libraryGroupStyle;
  final bool groupSingleBooks;
  final String listenerName;

  AppSettings copyWith({
    int? skipBackSeconds,
    int? skipForwardSeconds,
    String? accentPreset,
    String? libraryViewMode,
    bool? cleanAlbumPrefixes,
    LibraryGroupBy? libraryGroupBy,
    LibraryGroupStyle? libraryGroupStyle,
    bool? groupSingleBooks,
    String? listenerName,
  }) {
    final trimmedName = listenerName?.trim();
    return AppSettings(
      skipBackSeconds: skipBackSeconds ?? this.skipBackSeconds,
      skipForwardSeconds: skipForwardSeconds ?? this.skipForwardSeconds,
      accentPreset: accentPreset ?? this.accentPreset,
      libraryViewMode: libraryViewMode ?? this.libraryViewMode,
      cleanAlbumPrefixes: cleanAlbumPrefixes ?? this.cleanAlbumPrefixes,
      libraryGroupBy: libraryGroupBy ?? this.libraryGroupBy,
      libraryGroupStyle: libraryGroupStyle ?? this.libraryGroupStyle,
      groupSingleBooks: groupSingleBooks ?? this.groupSingleBooks,
      listenerName: trimmedName != null && trimmedName.isNotEmpty
          ? trimmedName
          : (listenerName != null ? 'Listener' : this.listenerName),
    );
  }

  Map<String, Object?> toMap() => {
        'id': 1,
        'skip_back_seconds': skipBackSeconds,
        'skip_forward_seconds': skipForwardSeconds,
        'accent_preset': accentPreset,
        'library_view_mode': libraryViewMode,
        'clean_album_prefixes': cleanAlbumPrefixes ? 1 : 0,
        'library_group_by': libraryGroupBy.dbValue,
        'library_group_style': libraryGroupStyle.dbValue,
        'group_single_books': groupSingleBooks ? 1 : 0,
        'listener_name': listenerName,
      };

  factory AppSettings.fromMap(Map<String, Object?> map) {
    final rawName = ((map['listener_name'] as String?) ?? '').trim();
    return AppSettings(
      skipBackSeconds: (map['skip_back_seconds'] as int?) ?? 15,
      skipForwardSeconds: (map['skip_forward_seconds'] as int?) ?? 15,
      accentPreset: (map['accent_preset'] as String?) ?? 'amber',
      libraryViewMode:
          normalizeLibraryViewMode(map['library_view_mode'] as String?),
      cleanAlbumPrefixes: ((map['clean_album_prefixes'] as int?) ?? 1) == 1,
      libraryGroupBy:
          LibraryGroupBy.fromDb(map['library_group_by'] as String?),
      libraryGroupStyle:
          LibraryGroupStyle.fromDb(map['library_group_style'] as String?),
      groupSingleBooks: ((map['group_single_books'] as int?) ?? 0) == 1,
      listenerName: rawName.isEmpty ? 'Listener' : rawName,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettings &&
          skipBackSeconds == other.skipBackSeconds &&
          skipForwardSeconds == other.skipForwardSeconds &&
          accentPreset == other.accentPreset &&
          libraryViewMode == other.libraryViewMode &&
          cleanAlbumPrefixes == other.cleanAlbumPrefixes &&
          libraryGroupBy == other.libraryGroupBy &&
          libraryGroupStyle == other.libraryGroupStyle &&
          groupSingleBooks == other.groupSingleBooks &&
          listenerName == other.listenerName;

  @override
  int get hashCode => Object.hash(
        skipBackSeconds,
        skipForwardSeconds,
        accentPreset,
        libraryViewMode,
        cleanAlbumPrefixes,
        libraryGroupBy,
        libraryGroupStyle,
        groupSingleBooks,
        listenerName,
      );
}

class BookWithDetails {
  const BookWithDetails({
    required this.book,
    required this.chapters,
    this.playbackState,
    this.bookmarks = const [],
  });

  final Book book;
  final List<Chapter> chapters;
  final PlaybackStateRecord? playbackState;
  final List<Bookmark> bookmarks;

  int get effectiveTotalDurationMs {
    if (book.totalDurationMs > 0) return book.totalDurationMs;
    return chapters.fold<int>(0, (sum, c) => sum + c.durationMs);
  }

  int get globalPositionMs => playbackState?.globalPositionMs ?? 0;

  /// Stopping this close to the start still counts as not having started.
  static const int startGraceMs = 5000;

  /// Whether to show any progress. The exact position is kept either way.
  bool get hasStarted =>
      globalPositionMs > startGraceMs ||
      (globalPositionMs > 0 && (playbackState?.isFinished ?? false));

  double get progressFraction {
    final total = effectiveTotalDurationMs;
    if (total <= 0 || !hasStarted) return 0;
    return (globalPositionMs / total).clamp(0.0, 1.0);
  }

  int get remainingMs => math.max(
        0,
        effectiveTotalDurationMs - (hasStarted ? globalPositionMs : 0),
      );

  Chapter? get currentChapter {
    if (chapters.isEmpty) return null;
    final currentId = playbackState?.currentChapterId;
    if (currentId == null) return chapters.first;
    return chapters.firstWhere(
      (c) => c.id == currentId,
      orElse: () => chapters.first,
    );
  }
}
