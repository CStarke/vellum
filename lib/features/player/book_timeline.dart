import '../../core/models/audiobook.dart';

class TimelineTarget {
  const TimelineTarget({
    required this.chapterIndex,
    required this.chapter,
    required this.positionInChapterMs,
    required this.fileSeekPositionMs,
    required this.globalPositionMs,
  });

  final int chapterIndex;
  final Chapter chapter;
  final int positionInChapterMs;
  final int fileSeekPositionMs;
  final int globalPositionMs;
}

/// Maps between chapter-local offsets and a single continuous book timeline
/// for both multi-file and single-file chaptered audiobooks.
class BookTimeline {
  BookTimeline(this.chapters)
      : isSingleFile = _detectSingleFile(chapters),
        _chapterGlobalStarts = _computeGlobalStarts(chapters),
        totalDurationMs = _computeTotalDuration(chapters);

  final List<Chapter> chapters;
  final bool isSingleFile;
  final List<int> _chapterGlobalStarts;
  final int totalDurationMs;

  static bool _detectSingleFile(List<Chapter> chapters) {
    if (chapters.isEmpty) return true;
    final firstPath = chapters.first.filePath;
    return chapters.every((c) => c.filePath == firstPath);
  }

  static List<int> _computeGlobalStarts(List<Chapter> chapters) {
    if (chapters.isEmpty) return const [];
    final single = _detectSingleFile(chapters);
    if (single) {
      return chapters.map((c) => c.startOffsetMs).toList(growable: false);
    }
    final starts = <int>[];
    var running = 0;
    for (final c in chapters) {
      starts.add(running);
      running += c.durationMs > 0 ? c.durationMs : 0;
    }
    return starts;
  }

  static int _computeTotalDuration(List<Chapter> chapters) {
    if (chapters.isEmpty) return 0;
    if (_detectSingleFile(chapters)) {
      final last = chapters.last;
      return last.startOffsetMs + last.durationMs;
    }
    return chapters.fold<int>(0, (sum, c) => sum + (c.durationMs > 0 ? c.durationMs : 0));
  }

  int chapterGlobalStartMs(int chapterIndex) {
    if (chapters.isEmpty) return 0;
    final idx = chapterIndex.clamp(0, chapters.length - 1);
    return _chapterGlobalStarts[idx];
  }

  int toGlobalMs(int chapterIndex, int positionInChapterMs) {
    if (chapters.isEmpty) return 0;
    final idx = chapterIndex.clamp(0, chapters.length - 1);
    final safePos = positionInChapterMs < 0 ? 0 : positionInChapterMs;
    return _chapterGlobalStarts[idx] + safePos;
  }

  TimelineTarget fromGlobalMs(int globalMs) {
    if (chapters.isEmpty) {
      throw StateError('BookTimeline cannot resolve position with no chapters.');
    }

    final clampedGlobal = totalDurationMs > 0
        ? globalMs.clamp(0, totalDurationMs)
        : (globalMs < 0 ? 0 : globalMs);

    var matchedIdx = 0;
    for (var i = 0; i < chapters.length; i++) {
      if (_chapterGlobalStarts[i] <= clampedGlobal) {
        matchedIdx = i;
      } else {
        break;
      }
    }

    final chapter = chapters[matchedIdx];
    final posInChapter = (clampedGlobal - _chapterGlobalStarts[matchedIdx])
        .clamp(0, chapter.durationMs > 0 ? chapter.durationMs : 1 << 30);
    final fileSeek = isSingleFile
        ? (chapter.startOffsetMs + posInChapter)
        : posInChapter;

    return TimelineTarget(
      chapterIndex: matchedIdx,
      chapter: chapter,
      positionInChapterMs: posInChapter,
      fileSeekPositionMs: fileSeek,
      globalPositionMs: clampedGlobal,
    );
  }

  TimelineTarget skipBy(int currentGlobalMs, int deltaSeconds) {
    return fromGlobalMs(currentGlobalMs + (deltaSeconds * 1000));
  }

  int findChapterIndexForFilePosition(int? playlistIndex, int filePositionMs) {
    if (chapters.isEmpty) return 0;
    if (!isSingleFile) {
      return (playlistIndex ?? 0).clamp(0, chapters.length - 1);
    }
    var idx = 0;
    for (var i = 0; i < chapters.length; i++) {
      if (chapters[i].startOffsetMs <= filePositionMs) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }
}
