import 'dart:math' as math;

enum AudiobookFormat {
  multiFile('multi_file', 'Multi-file Chapters'),
  m4b('m4b', 'M4B / MP4 Chapters'),
  id3Chap('id3_chap', 'MP3 Chapter Tags'),
  vorbisChap('vorbis_chap', 'Ogg / FLAC Chapters'),
  cueSheet('cue_sheet', 'CUE Sheet'),
  singleFile('single_file', 'Single Audio File');

  const AudiobookFormat(this.dbValue, this.label);

  final String dbValue;
  final String label;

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

  Book copyWith({
    String? displayTitle,
    String? author,
    String? narrator,
    String? seriesName,
    String? seriesIndex,
    String? coverPath,
    int? totalDurationMs,
    bool? hasCustomMetadata,
  }) {
    return Book(
      id: id,
      rootId: rootId,
      rawAlbum: rawAlbum,
      displayTitle: displayTitle ?? this.displayTitle,
      author: author ?? this.author,
      narrator: narrator ?? this.narrator,
      seriesName: seriesName ?? this.seriesName,
      seriesIndex: seriesIndex ?? this.seriesIndex,
      folderPath: folderPath,
      coverPath: coverPath ?? this.coverPath,
      totalDurationMs: totalDurationMs ?? this.totalDurationMs,
      formatKind: formatKind,
      contentHash: contentHash,
      addedAtMs: addedAtMs,
      hasCustomMetadata: hasCustomMetadata ?? this.hasCustomMetadata,
    );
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

  int get endOffsetMs => startOffsetMs + durationMs;

  Chapter copyWith({
    int? durationMs,
    String? title,
  }) {
    return Chapter(
      id: id,
      bookId: bookId,
      indexNum: indexNum,
      title: title ?? this.title,
      filePath: filePath,
      startOffsetMs: startOffsetMs,
      durationMs: durationMs ?? this.durationMs,
      trackNum: trackNum,
      discNum: discNum,
    );
  }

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

class PlaybackStateRecord {
  const PlaybackStateRecord({
    required this.bookId,
    required this.currentChapterId,
    required this.positionInChapterMs,
    required this.globalPositionMs,
    required this.lastPlayedAtMs,
    this.isFinished = false,
  });

  final String bookId;
  final String currentChapterId;
  final int positionInChapterMs;
  final int globalPositionMs;
  final int lastPlayedAtMs;
  final bool isFinished;

  Map<String, Object?> toMap() => {
        'book_id': bookId,
        'current_chapter_id': currentChapterId,
        'position_in_chapter_ms': positionInChapterMs,
        'global_position_ms': globalPositionMs,
        'last_played_at_ms': lastPlayedAtMs,
        'is_finished': isFinished ? 1 : 0,
      };

  factory PlaybackStateRecord.fromMap(Map<String, Object?> map) =>
      PlaybackStateRecord(
        bookId: map['book_id']! as String,
        currentChapterId: map['current_chapter_id']! as String,
        positionInChapterMs: (map['position_in_chapter_ms'] as int?) ?? 0,
        globalPositionMs: (map['global_position_ms'] as int?) ?? 0,
        lastPlayedAtMs: (map['last_played_at_ms'] as int?) ?? 0,
        isFinished: ((map['is_finished'] as int?) ?? 0) == 1,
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

class AppSettings {
  const AppSettings({
    this.skipBackSeconds = 15,
    this.skipForwardSeconds = 15,
    this.accentPreset = 'amber',
    this.libraryViewMode = 'grid',
    this.cleanAlbumPrefixes = true,
  });

  final int skipBackSeconds;
  final int skipForwardSeconds;
  final String accentPreset;
  final String libraryViewMode;
  final bool cleanAlbumPrefixes;

  AppSettings copyWith({
    int? skipBackSeconds,
    int? skipForwardSeconds,
    String? accentPreset,
    String? libraryViewMode,
    bool? cleanAlbumPrefixes,
  }) {
    return AppSettings(
      skipBackSeconds: skipBackSeconds ?? this.skipBackSeconds,
      skipForwardSeconds: skipForwardSeconds ?? this.skipForwardSeconds,
      accentPreset: accentPreset ?? this.accentPreset,
      libraryViewMode: libraryViewMode ?? this.libraryViewMode,
      cleanAlbumPrefixes: cleanAlbumPrefixes ?? this.cleanAlbumPrefixes,
    );
  }

  Map<String, Object?> toMap() => {
        'id': 1,
        'skip_back_seconds': skipBackSeconds,
        'skip_forward_seconds': skipForwardSeconds,
        'accent_preset': accentPreset,
        'library_view_mode': libraryViewMode,
        'clean_album_prefixes': cleanAlbumPrefixes ? 1 : 0,
      };

  factory AppSettings.fromMap(Map<String, Object?> map) => AppSettings(
        skipBackSeconds: (map['skip_back_seconds'] as int?) ?? 15,
        skipForwardSeconds: (map['skip_forward_seconds'] as int?) ?? 15,
        accentPreset: (map['accent_preset'] as String?) ?? 'amber',
        libraryViewMode: (map['library_view_mode'] as String?) ?? 'grid',
        cleanAlbumPrefixes: ((map['clean_album_prefixes'] as int?) ?? 1) == 1,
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

  double get progressFraction {
    final total = effectiveTotalDurationMs;
    if (total <= 0) return 0;
    return (globalPositionMs / total).clamp(0.0, 1.0);
  }

  int get remainingMs => math.max(0, effectiveTotalDurationMs - globalPositionMs);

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
