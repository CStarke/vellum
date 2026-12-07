import 'dart:convert';
import 'dart:io';

import 'parser_utils.dart';

class CueSheetData {
  const CueSheetData({
    this.albumTitle,
    this.performer,
    this.targetAudioFileName,
    this.chapters = const [],
  });

  final String? albumTitle;
  final String? performer;
  final String? targetAudioFileName;
  final List<ExtractedChapter> chapters;
}

class CueParser {
  static final RegExp _lineSplitRe = RegExp(r'\r?\n');
  static final RegExp _fileRe = RegExp(r'^FILE\s+"([^"]+)"', caseSensitive: false);
  static final RegExp _fileUnquotedRe =
      RegExp(r'^FILE\s+(\S+)', caseSensitive: false);
  static final RegExp _titleRe =
      RegExp(r'^TITLE\s+"?(.+?)"?$', caseSensitive: false);
  static final RegExp _performerRe =
      RegExp(r'^PERFORMER\s+"?(.+?)"?$', caseSensitive: false);
  static final RegExp _trackRe =
      RegExp(r'^TRACK\s+(\d+)\s+AUDIO', caseSensitive: false);
  static final RegExp _indexRe = RegExp(
    r'^INDEX\s+0*1\s+(\d+):(\d{1,2}):(\d{1,2})',
    caseSensitive: false,
  );

  static Future<CueSheetData> parseFile(
    String cuePath, {
    int totalAudioDurationMs = 0,
  }) async {
    final bytes = await File(cuePath).readAsBytes();
    String content;
    try {
      content = utf8.decode(bytes);
    } on FormatException {
      content = latin1.decode(bytes, allowInvalid: true);
    }
    return parseString(
      content,
      totalAudioDurationMs: totalAudioDurationMs,
    );
  }

  static CueSheetData parseString(
    String content, {
    int totalAudioDurationMs = 0,
  }) {
    final cleanContent =
        content.startsWith('\uFEFF') ? content.substring(1) : content;
    String? albumTitle;
    String? albumPerformer;
    String? trackPerformerFallback;
    String? targetFile;

    final tracks = <_RawCueTrack>[];
    _RawCueTrack? current;

    for (final rawLine in cleanContent.split(_lineSplitRe)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final fm = _fileRe.firstMatch(line) ?? _fileUnquotedRe.firstMatch(line);
      if (fm != null) {
        targetFile ??= fm.group(1);
        continue;
      }

      final trk = _trackRe.firstMatch(line);
      if (trk != null) {
        current = _RawCueTrack(index: int.parse(trk.group(1)!));
        tracks.add(current);
        continue;
      }

      final ttl = _titleRe.firstMatch(line);
      if (ttl != null) {
        if (current == null) {
          albumTitle ??= ttl.group(1)!.trim();
        } else {
          current.title ??= ttl.group(1)!.trim();
        }
        continue;
      }

      final perf = _performerRe.firstMatch(line);
      if (perf != null) {
        final name = perf.group(1)!.trim();
        if (name.isNotEmpty) {
          if (current == null) {
            albumPerformer ??= name;
          } else {
            trackPerformerFallback ??= name;
          }
        }
        continue;
      }

      final idx = _indexRe.firstMatch(line);
      if (idx != null && current != null) {
        final mins = int.parse(idx.group(1)!);
        final secs = int.parse(idx.group(2)!);
        final frames = int.parse(idx.group(3)!); // 75 frames per second
        current.startMs =
            ((mins * 60 + secs) * 1000) + ((frames * 1000) / 75).round();
      }
    }

    final valid = tracks.where((t) => t.startMs != null).toList()
      ..sort((a, b) {
        final cmp = a.startMs!.compareTo(b.startMs!);
        return cmp != 0 ? cmp : a.index.compareTo(b.index);
      });

    final chapters = finalizeChapterDurations(
      [
        for (var i = 0; i < valid.length; i++)
          (
            valid[i].startMs!,
            (valid[i].title != null && valid[i].title!.isNotEmpty)
                ? valid[i].title!
                : 'Chapter ${i + 1}',
          ),
      ],
      totalAudioDurationMs,
    );

    return CueSheetData(
      albumTitle: albumTitle,
      performer: albumPerformer ?? trackPerformerFallback,
      targetAudioFileName: targetFile,
      chapters: chapters,
    );
  }
}

class _RawCueTrack {
  _RawCueTrack({required this.index});

  final int index;
  String? title;
  int? startMs;
}
