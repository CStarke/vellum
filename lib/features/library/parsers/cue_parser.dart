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
  static Future<CueSheetData> parseFile(
    String cuePath, {
    int totalAudioDurationMs = 0,
  }) async {
    final content = await File(cuePath).readAsString();
    return parseString(
      content,
      totalAudioDurationMs: totalAudioDurationMs,
    );
  }

  static CueSheetData parseString(
    String content, {
    int totalAudioDurationMs = 0,
  }) {
    String? albumTitle;
    String? albumPerformer;
    String? targetFile;

    final tracks = <_RawCueTrack>[];
    _RawCueTrack? current;

    final fileRe = RegExp(r'^FILE\s+"([^"]+)"', caseSensitive: false);
    final fileUnquotedRe = RegExp(r'^FILE\s+(\S+)', caseSensitive: false);
    final titleRe = RegExp(r'^TITLE\s+"?(.+?)"?$', caseSensitive: false);
    final performerRe =
        RegExp(r'^PERFORMER\s+"?(.+?)"?$', caseSensitive: false);
    final trackRe =
        RegExp(r'^TRACK\s+(\d+)\s+AUDIO', caseSensitive: false);
    final indexRe = RegExp(
      r'^INDEX\s+01\s+(\d+):(\d{2}):(\d{2})',
      caseSensitive: false,
    );

    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final fm = fileRe.firstMatch(line) ?? fileUnquotedRe.firstMatch(line);
      if (fm != null) {
        targetFile ??= fm.group(1);
        continue;
      }

      final trk = trackRe.firstMatch(line);
      if (trk != null) {
        current = _RawCueTrack(index: int.parse(trk.group(1)!));
        tracks.add(current);
        continue;
      }

      final ttl = titleRe.firstMatch(line);
      if (ttl != null) {
        if (current == null) {
          albumTitle ??= ttl.group(1)!.trim();
        } else {
          current.title ??= ttl.group(1)!.trim();
        }
        continue;
      }

      final perf = performerRe.firstMatch(line);
      if (perf != null) {
        if (current == null) {
          albumPerformer ??= perf.group(1)!.trim();
        }
        continue;
      }

      final idx = indexRe.firstMatch(line);
      if (idx != null && current != null) {
        final mins = int.parse(idx.group(1)!);
        final secs = int.parse(idx.group(2)!);
        final frames = int.parse(idx.group(3)!); // 75 frames per second
        current.startMs =
            ((mins * 60 + secs) * 1000) + ((frames * 1000) / 75).round();
      }
    }

    final valid = tracks.where((t) => t.startMs != null).toList()
      ..sort((a, b) => a.startMs!.compareTo(b.startMs!));

    final chapters = <ExtractedChapter>[];
    for (var i = 0; i < valid.length; i++) {
      final cur = valid[i];
      final start = cur.startMs!;
      final nextStart = i + 1 < valid.length
          ? valid[i + 1].startMs!
          : totalAudioDurationMs;
      final dur = nextStart > start ? nextStart - start : 0;
      chapters.add(
        ExtractedChapter(
          title: (cur.title != null && cur.title!.isNotEmpty)
              ? cur.title!
              : 'Chapter ${i + 1}',
          startOffsetMs: start,
          durationMs: dur,
        ),
      );
    }

    return CueSheetData(
      albumTitle: albumTitle,
      performer: albumPerformer,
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
