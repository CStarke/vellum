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
  factory BookTimeline(List<Chapter> chapters) {
    final single = _detectSingleFile(chapters);
    final starts = _computeGlobalStarts(chapters, isSingleFile: single);
    final total = _computeTotalDuration(chapters, isSingleFile: single);
    return BookTimeline._(chapters, single, starts, total);
  }

  BookTimeline._(
    this.chapters,
    this.isSingleFile,
    this._chapterGlobalStarts,
    this.totalDurationMs,
  );

  final List<Chapter> chapters;
  final bool isSingleFile;
  final List<int> _chapterGlobalStarts;
  final int totalDurationMs;

  static bool _detectSingleFile(List<Chapter> chapters) {
    if (chapters.isEmpty) return true;
    final firstPath = chapters.first.filePath;
    return chapters.every((c) => c.filePath == firstPath);
  }

  static List<int> _computeGlobalStarts(
    List<Chapter> chapters, {
    required bool isSingleFile,
  }) {
    if (chapters.isEmpty) return const [];
    if (isSingleFile) {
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

  static int _computeTotalDuration(
    List<Chapter> chapters, {
    required bool isSingleFile,
  }) {
    if (chapters.isEmpty) return 0;
    if (isSingleFile) {
      final last = chapters.last;
      return last.startOffsetMs + last.durationMs;
    }
    return chapters.fold<int>(
      0,
      (sum, c) => sum + (c.durationMs > 0 ? c.durationMs : 0),
    );
  }

  int toGlobalMs(int chapterIndex, int positionInChapterMs) {
    if (chapters.isEmpty) return 0;
    final idx = chapterIndex.clamp(0, chapters.length - 1);
    final safePos = positionInChapterMs < 0 ? 0 : positionInChapterMs;
    return _chapterGlobalStarts[idx] + safePos;
  }

  TimelineTarget fromChapter(int chapterIndex, [int positionInChapterMs = 0]) {
    if (chapters.isEmpty) {
      throw StateError('BookTimeline cannot resolve position with no chapters.');
    }
    final idx = chapterIndex.clamp(0, chapters.length - 1);
    final chapter = chapters[idx];
    final maxPos = chapter.durationMs > 0 ? chapter.durationMs : 1 << 30;
    final posInChapter = positionInChapterMs.clamp(0, maxPos);
    return TimelineTarget(
      chapterIndex: idx,
      chapter: chapter,
      positionInChapterMs: posInChapter,
      fileSeekPositionMs:
          isSingleFile ? (chapter.startOffsetMs + posInChapter) : posInChapter,
      globalPositionMs: _chapterGlobalStarts[idx] + posInChapter,
    );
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
      final start = _chapterGlobalStarts[i];
      if (start < clampedGlobal) {
        matchedIdx = i;
      } else if (start == clampedGlobal) {
        // When consecutive unmeasured chapters share the same global start
        // (durationMs == 0), land on the first chapter at that boundary.
        if (i == 0 || start > _chapterGlobalStarts[i - 1]) {
          matchedIdx = i;
        }
      } else {
        break;
      }
    }

    return fromChapter(matchedIdx, clampedGlobal - _chapterGlobalStarts[matchedIdx]);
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
