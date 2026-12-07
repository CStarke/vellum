import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'parser_utils.dart';

class Mp4Parser {
  static _Mp4Box? _findBox(List<_Mp4Box> boxes, String type) {
    for (final box in boxes) {
      if (box.type == type) return box;
    }
    return null;
  }
  static Future<ExtractedAudioMetadata> parseFile(String filePath) async {
    final raf = await File(filePath).open();
    try {
      final fileLen = await raf.length();
      final topBoxes = await _readBoxes(raf, 0, fileLen, fileLength: fileLen);
      final moov = _findBox(topBoxes, 'moov');
      if (moov == null) return const ExtractedAudioMetadata();

      final moovChildren =
          await _readBoxes(raf, moov.dataStart, moov.end, fileLength: fileLen);
      var durationMs = 0;

      // 1. Duration from mvhd
      final mvhd = _findBox(moovChildren, 'mvhd');
      if (mvhd != null) {
        durationMs = await _parseMvhdDurationMs(raf, mvhd, fileLen);
      }

      // 2. Metadata & Nero chpl from udta
      String? title;
      String? album;
      String? artist;
      String? albumArtist;
      String? composer;
      String? narrator;
      String? seriesName;
      String? seriesIndex;
      int? trackNumber;
      int? discNumber;
      Uint8List? coverBytes;
      String? coverExt;
      var chapters = <ExtractedChapter>[];

      final udta = _findBox(moovChildren, 'udta');
      if (udta != null) {
        final udtaChildren = await _readBoxes(
          raf,
          udta.dataStart,
          udta.end,
          fileLength: fileLen,
        );
        final meta = _findBox(udtaChildren, 'meta');
        if (meta != null && meta.dataSize > 4) {
          // 'meta' is normally a FullBox (+4 bytes), though some muxers omit version+flags.
          var metaChildren = await _readBoxes(
            raf,
            meta.dataStart + 4,
            meta.end,
            fileLength: fileLen,
          );
          if (_findBox(metaChildren, 'ilst') == null) {
            metaChildren = await _readBoxes(
              raf,
              meta.dataStart,
              meta.end,
              fileLength: fileLen,
            );
          }
          final ilst = _findBox(metaChildren, 'ilst');
          if (ilst != null) {
            final items = await _readBoxes(
              raf,
              ilst.dataStart,
              ilst.end,
              fileLength: fileLen,
            );
            for (final item in items) {
              if (item.type == '----') {
                final children = await _readBoxes(
                  raf,
                  item.dataStart,
                  item.end,
                  fileLength: fileLen,
                );
                final nameAtom = _findBox(children, 'name');
                final dataAtom = _findBox(children, 'data');
                if (nameAtom != null &&
                    nameAtom.dataSize > 4 &&
                    dataAtom != null &&
                    dataAtom.dataSize > 8) {
                  final nameBytes = await readFileSlice(
                    raf,
                    nameAtom.dataStart + 4,
                    (nameAtom.dataSize - 4).clamp(0, 1024),
                    fileLength: fileLen,
                  );
                  final freeformName = utf8
                      .decode(nameBytes, allowMalformed: true)
                      .trim();
                  final raw = await readFileSlice(
                    raf,
                    dataAtom.dataStart,
                    dataAtom.dataSize.clamp(0, 1024 * 1024),
                    fileLength: fileLen,
                  );
                  if (raw.length > 8) {
                    final typeIndicator = readUint32BEAt(raw, 0) & 0x00FFFFFF;
                    final val = _decodeDataText(
                      typeIndicator,
                      Uint8List.sublistView(raw, 8),
                    );
                    if (val != null) {
                      applyCustomTag(
                        freeformName,
                        val,
                        onNarrator: (v) => narrator ??= v,
                        onAuthor: (v) => albumArtist ??= v,
                        onSeriesName: (v) => seriesName ??= v,
                        onSeriesIndex: (v) => seriesIndex ??= v,
                      );
                    }
                  }
                }
                continue;
              }
              final dataAtom = _findBox(
                await _readBoxes(
                  raf,
                  item.dataStart,
                  item.end,
                  fileLength: fileLen,
                ),
                'data',
              );
              if (dataAtom == null || dataAtom.dataSize <= 8) continue;
              final raw = await readFileSlice(
                raf,
                dataAtom.dataStart,
                dataAtom.dataSize.clamp(0, 16 * 1024 * 1024),
                fileLength: fileLen,
              );
              if (raw.length <= 8) continue;
              final typeIndicator = readUint32BEAt(raw, 0) & 0x00FFFFFF;
              final payload = Uint8List.sublistView(raw, 8);

              switch (item.type) {
                case '\u00A9nam':
                  title ??= _decodeDataText(typeIndicator, payload);
                  break;
                case '\u00A9alb':
                  album ??= _decodeDataText(typeIndicator, payload);
                  break;
                case '\u00A9ART':
                  artist ??= _decodeDataText(typeIndicator, payload);
                  break;
                case 'aART':
                  albumArtist ??= _decodeDataText(typeIndicator, payload);
                  break;
                case '\u00A9wrt':
                  composer ??= _decodeDataText(typeIndicator, payload);
                  break;
                case '\u00A9nrt':
                  narrator ??= _decodeDataText(typeIndicator, payload);
                  break;
                case 'trkn':
                  if (payload.length >= 4) {
                    trackNumber ??= (payload[2] << 8) | payload[3];
                    if (trackNumber == 0) trackNumber = null;
                  }
                  break;
                case 'disk':
                  if (payload.length >= 4) {
                    discNumber ??= (payload[2] << 8) | payload[3];
                    if (discNumber == 0) discNumber = null;
                  }
                  break;
                case 'covr':
                  if (coverBytes == null && payload.isNotEmpty) {
                    coverBytes = Uint8List.fromList(payload);
                    coverExt = typeIndicator == 14
                        ? 'png'
                        : imageExtensionFromMimeOrBytes(null, coverBytes);
                  }
                  break;
              }
            }
          }
        }

        final chpl = _findBox(udtaChildren, 'chpl');
        if (chpl != null) {
          chapters = await _parseChpl(raf, chpl, durationMs, fileLen);
        }
      }

      // 3. Fallback to QuickTime chapter track (tref -> chap) if chpl is empty
      if (chapters.isEmpty) {
        final traks = moovChildren.where((b) => b.type == 'trak').toList();
        chapters = await _parseQuickTimeChapterTrack(
          raf,
          traks,
          durationMs,
          fileLen,
        );
      }

      return ExtractedAudioMetadata(
        title: title,
        album: album,
        artist: artist,
        albumArtist: albumArtist,
        composer: composer,
        narrator: narrator,
        seriesName: seriesName,
        seriesIndex: seriesIndex,
        trackNumber: trackNumber,
        discNumber: discNumber,
        durationMs: durationMs,
        coverBytes: coverBytes,
        coverExtension: coverExt,
        chapters: chapters,
      );
    } finally {
      await raf.close();
    }
  }

  static String? _decodeDataText(int typeIndicator, Uint8List payload) {
    final text = typeIndicator == 2
        ? decodeId3Text(2, payload)
        : utf8.decode(payload, allowMalformed: true).replaceAll('\u0000', '').trim();
    return text.isEmpty ? null : text;
  }

  static Future<int> _parseMvhdDurationMs(
    RandomAccessFile raf,
    _Mp4Box mvhd,
    int fileLen,
  ) async {
    final bytes = await readFileSlice(
      raf,
      mvhd.dataStart,
      mvhd.dataSize,
      fileLength: fileLen,
    );
    if (bytes.length < 20) return 0;
    final version = bytes[0];
    if (version == 1 && bytes.length >= 32) {
      final timescale = readUint32BEAt(bytes, 20);
      final duration = readUint64BEAt(bytes, 24);
      if (timescale <= 0 || duration >= 0x7FFFFFFFFFFFFFFF) return 0;
      return ((duration * 1000) / timescale).round();
    } else {
      final timescale = readUint32BEAt(bytes, 12);
      final duration = readUint32BEAt(bytes, 16);
      if (timescale <= 0 || duration == 0xFFFFFFFF) return 0;
      return ((duration * 1000) / timescale).round();
    }
  }

  static Future<List<ExtractedChapter>> _parseChpl(
    RandomAccessFile raf,
    _Mp4Box chpl,
    int totalDurationMs,
    int fileLen,
  ) async {
    final bytes = await readFileSlice(
      raf,
      chpl.dataStart,
      chpl.dataSize.clamp(0, 4 * 1024 * 1024),
      fileLength: fileLen,
    );
    if (bytes.length < 9) return [];

    // FullBox: version(1), flags(3), reserved(1 or 4), entryCount(1 or 4)
    final version = bytes[0];
    var pos = version == 1 ? 8 : 4;
    if (pos >= bytes.length) return [];
    final rawCount = version == 1 ? readUint32BEAt(bytes, 5) : bytes[4];
    final count = rawCount.clamp(0, 20000);
    pos = version == 1 ? 9 : 5;

    final rawChapters = <(int startMs, String title)>[];
    for (var i = 0; i < count && pos + 9 <= bytes.length; i++) {
      final start100ns = readUint64BEAt(bytes, pos);
      pos += 8;
      final nameLen = bytes[pos++];
      if (pos + nameLen > bytes.length) break;
      final title = utf8
          .decode(Uint8List.sublistView(bytes, pos, pos + nameLen),
              allowMalformed: true)
          .replaceAll('\u0000', '')
          .trim();
      pos += nameLen;
      rawChapters.add((
        start100ns ~/ 10000,
        title.isEmpty ? 'Chapter ${i + 1}' : title,
      ));
    }

    return finalizeChapterDurations(rawChapters, totalDurationMs);
  }

  static Future<List<ExtractedChapter>> _parseQuickTimeChapterTrack(
    RandomAccessFile raf,
    List<_Mp4Box> traks,
    int totalDurationMs,
    int fileLen,
  ) async {
    final trackById = <int, _Mp4Box>{};
    int? chapterTrackId;

    for (final trak in traks) {
      final children = await _readBoxes(
        raf,
        trak.dataStart,
        trak.end,
        fileLength: fileLen,
      );
      final tkhd = _findBox(children, 'tkhd');
      if (tkhd != null) {
        final tkhdBytes = await readFileSlice(
          raf,
          tkhd.dataStart,
          24,
          fileLength: fileLen,
        );
        if (tkhdBytes.length >= 16) {
          final version = tkhdBytes[0];
          final id = version == 1
              ? (tkhdBytes.length >= 24 ? readUint32BEAt(tkhdBytes, 20) : 0)
              : readUint32BEAt(tkhdBytes, 12);
          if (id > 0) trackById[id] = trak;
        }
      }

      final tref = _findBox(children, 'tref');
      if (tref != null && chapterTrackId == null) {
        final trefChildren = await _readBoxes(
          raf,
          tref.dataStart,
          tref.end,
          fileLength: fileLen,
        );
        final chap = _findBox(trefChildren, 'chap');
        if (chap != null && chap.dataSize >= 4) {
          final chapBytes = await readFileSlice(
            raf,
            chap.dataStart,
            4,
            fileLength: fileLen,
          );
          if (chapBytes.length == 4) {
            chapterTrackId = readUint32BEAt(chapBytes, 0);
          }
        }
      }
    }

    if (chapterTrackId == null) return [];
    final chapTrak = trackById[chapterTrackId];
    if (chapTrak == null) return [];

    final trakChildren = await _readBoxes(
      raf,
      chapTrak.dataStart,
      chapTrak.end,
      fileLength: fileLen,
    );
    final mdia = _findBox(trakChildren, 'mdia');
    if (mdia == null) return [];
    final mdiaChildren = await _readBoxes(
      raf,
      mdia.dataStart,
      mdia.end,
      fileLength: fileLen,
    );

    var timescale = 1000;
    final mdhd = _findBox(mdiaChildren, 'mdhd');
    if (mdhd != null) {
      final b = await readFileSlice(
        raf,
        mdhd.dataStart,
        24,
        fileLength: fileLen,
      );
      if (b.length >= 16) {
        final version = b[0];
        final ts = version == 1 && b.length >= 24
            ? readUint32BEAt(b, 20)
            : readUint32BEAt(b, 12);
        if (ts > 0) timescale = ts;
      }
    }

    final minf = _findBox(mdiaChildren, 'minf');
    if (minf == null) return [];
    final minfChildren = await _readBoxes(
      raf,
      minf.dataStart,
      minf.end,
      fileLength: fileLen,
    );
    final stbl = _findBox(minfChildren, 'stbl');
    if (stbl == null) return [];
    final stblChildren = await _readBoxes(
      raf,
      stbl.dataStart,
      stbl.end,
      fileLength: fileLen,
    );

    final sttsBox = _findBox(stblChildren, 'stts');
    final stszBox = _findBox(stblChildren, 'stsz');
    final stscBox = _findBox(stblChildren, 'stsc');
    final stcoBox = _findBox(stblChildren, 'stco');
    final co64Box = _findBox(stblChildren, 'co64');

    if (sttsBox == null || stszBox == null || stscBox == null) return [];
    if (stcoBox == null && co64Box == null) return [];

    const maxChapterSamples = 100000;

    // Sample durations from stts
    final sttsBytes = await readFileSlice(
      raf,
      sttsBox.dataStart,
      sttsBox.dataSize.clamp(0, 4 * 1024 * 1024),
      fileLength: fileLen,
    );
    if (sttsBytes.length < 8) return [];
    final sttsCount = readUint32BEAt(sttsBytes, 4).clamp(0, maxChapterSamples);
    final sampleDurations = <int>[];
    var p = 8;
    for (var i = 0;
        i < sttsCount &&
            p + 8 <= sttsBytes.length &&
            sampleDurations.length < maxChapterSamples;
        i++) {
      final count = readUint32BEAt(sttsBytes, p);
      final delta = readUint32BEAt(sttsBytes, p + 4);
      p += 8;
      for (var j = 0;
          j < count && sampleDurations.length < maxChapterSamples;
          j++) {
        sampleDurations.add(delta);
      }
    }

    // Sample sizes from stsz
    final stszBytes = await readFileSlice(
      raf,
      stszBox.dataStart,
      stszBox.dataSize.clamp(0, 4 * 1024 * 1024),
      fileLength: fileLen,
    );
    if (stszBytes.length < 12) return [];
    final uniformSize = readUint32BEAt(stszBytes, 4);
    final sampleCount =
        readUint32BEAt(stszBytes, 8).clamp(0, maxChapterSamples);
    final sampleSizes = <int>[];
    if (uniformSize > 0) {
      for (var i = 0; i < sampleCount; i++) {
        sampleSizes.add(uniformSize);
      }
    } else {
      var sp = 12;
      for (var i = 0; i < sampleCount && sp + 4 <= stszBytes.length; i++) {
        sampleSizes.add(readUint32BEAt(stszBytes, sp));
        sp += 4;
      }
    }

    // Chunk offsets from stco/co64
    final chunkOffsets = <int>[];
    final offsetBox = stcoBox ?? co64Box;
    if (offsetBox != null) {
      final is64 = stcoBox == null;
      final entryBytes = is64 ? 8 : 4;
      final b = await readFileSlice(
        raf,
        offsetBox.dataStart,
        offsetBox.dataSize.clamp(0, 4 * 1024 * 1024),
        fileLength: fileLen,
      );
      if (b.length >= 8) {
        final count = readUint32BEAt(b, 4).clamp(0, maxChapterSamples);
        var cp = 8;
        for (var i = 0; i < count && cp + entryBytes <= b.length; i++) {
          chunkOffsets.add(is64 ? readUint64BEAt(b, cp) : readUint32BEAt(b, cp));
          cp += entryBytes;
        }
      }
    }

    // Sample-to-chunk mapping (stsc)
    final stscBytes = await readFileSlice(
      raf,
      stscBox.dataStart,
      stscBox.dataSize.clamp(0, 4 * 1024 * 1024),
      fileLength: fileLen,
    );
    if (stscBytes.length < 8) return [];
    final stscCount = readUint32BEAt(stscBytes, 4).clamp(0, maxChapterSamples);
    final stscEntries = <(int firstChunk, int samplesPerChunk)>[];
    var scp = 8;
    for (var i = 0; i < stscCount && scp + 12 <= stscBytes.length; i++) {
      stscEntries.add((
        readUint32BEAt(stscBytes, scp),
        readUint32BEAt(stscBytes, scp + 4),
      ));
      scp += 12;
    }

    final sampleOffsets = <int>[];
    var sampleIdx = 0;
    for (var chunkIdx = 0; chunkIdx < chunkOffsets.length; chunkIdx++) {
      final oneBasedChunk = chunkIdx + 1;
      var samplesInChunk = 1;
      for (final entry in stscEntries) {
        if (entry.$1 <= oneBasedChunk) {
          samplesInChunk = entry.$2;
        } else {
          break;
        }
      }
      var offset = chunkOffsets[chunkIdx];
      for (var s = 0; s < samplesInChunk && sampleIdx < sampleSizes.length; s++) {
        sampleOffsets.add(offset);
        offset += sampleSizes[sampleIdx];
        sampleIdx++;
      }
    }

    final count = math.min(
      sampleDurations.length,
      math.min(sampleSizes.length, sampleOffsets.length),
    );

    final rawChapters = <(int startMs, String title)>[];
    var runningTicks = 0;
    for (var i = 0; i < count; i++) {
      final startMs = ((runningTicks * 1000) / timescale).round();
      runningTicks += sampleDurations[i];

      final size = sampleSizes[i];
      if (size < 2 || size > 4096) {
        rawChapters.add((startMs, 'Chapter ${i + 1}'));
        continue;
      }
      final sampleData = await readFileSlice(
        raf,
        sampleOffsets[i],
        size,
        fileLength: fileLen,
      );
      if (sampleData.length < 2) {
        rawChapters.add((startMs, 'Chapter ${i + 1}'));
        continue;
      }

      final textLen = (sampleData[0] << 8) | sampleData[1];
      if (textLen <= 0 || 2 + textLen > sampleData.length) {
        rawChapters.add((startMs, 'Chapter ${i + 1}'));
        continue;
      }
      final textBytes = Uint8List.sublistView(sampleData, 2, 2 + textLen);
      final title = ((textBytes.length >= 2 &&
                  ((textBytes[0] == 0xFE && textBytes[1] == 0xFF) ||
                      (textBytes[0] == 0xFF && textBytes[1] == 0xFE)))
              ? decodeId3Text(1, textBytes)
              : utf8.decode(textBytes, allowMalformed: true))
          .replaceAll('\u0000', '')
          .trim();

      rawChapters.add((startMs, title.isEmpty ? 'Chapter ${i + 1}' : title));
    }

    return finalizeChapterDurations(rawChapters, totalDurationMs);
  }

  static Future<List<_Mp4Box>> _readBoxes(
    RandomAccessFile raf,
    int start,
    int end, {
    int? fileLength,
  }) async {
    final boxes = <_Mp4Box>[];
    var pos = start;
    while (pos + 8 <= end) {
      final header = await readFileSlice(
        raf,
        pos,
        8,
        fileLength: fileLength,
      );
      if (header.length < 8) break;
      var size = readUint32BEAt(header, 0);
      final type = latin1.decode(
        Uint8List.sublistView(header, 4, 8),
        allowInvalid: true,
      );
      var headerLen = 8;

      if (size == 1) {
        final ext = await readFileSlice(
          raf,
          pos + 8,
          8,
          fileLength: fileLength,
        );
        if (ext.length < 8) break;
        size = readUint64BEAt(ext, 0);
        headerLen = 16;
      } else if (size == 0) {
        size = end - pos;
      }

      if (size < headerLen || pos + size > end) break;
      boxes.add(
        _Mp4Box(
          type: type,
          dataStart: pos + headerLen,
          end: pos + size,
        ),
      );
      pos += size;
    }
    return boxes;
  }
}

class _Mp4Box {
  const _Mp4Box({
    required this.type,
    required this.dataStart,
    required this.end,
  });

  final String type;
  final int dataStart;
  final int end;

  int get dataSize => end - dataStart;
}
