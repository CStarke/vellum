import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/utils/debug_log.dart';
import 'parser_utils.dart';

class VorbisFlacParser {
  static final RegExp _chapStartRe = RegExp(r'^CHAPTER(\d+)$');
  static final RegExp _chapNameRe = RegExp(r'^CHAPTER(\d+)NAME$');
  static final RegExp _chapTimeRe =
      RegExp(r'^(\d+):(\d{2}):(\d{2})(?:[.,](\d{1,3}))?$');

  static Future<ExtractedAudioMetadata> parseFlac(String filePath) async {
    final raf = await File(filePath).open();
    try {
      final fileLen = await raf.length();
      var pos = 0;
      final lead = await readFileSlice(raf, 0, 10, fileLength: fileLen);
      if (lead.length >= 10 &&
          lead[0] == 0x49 &&
          lead[1] == 0x44 &&
          lead[2] == 0x33) {
        // Optional prepended ID3v2 header before fLaC stream.
        final hasFooter = (lead[5] & 0x10) != 0;
        pos = 10 + decodeSynchsafe32(lead, 6) + (hasFooter ? 10 : 0);
      }

      final magic = await readFileSlice(raf, pos, 4, fileLength: fileLen);
      if (magic.length < 4 ||
          latin1.decode(magic, allowInvalid: true) != 'fLaC') {
        return const ExtractedAudioMetadata();
      }

      pos += 4;
      var durationMs = 0;
      final tags = <String, String>{};
      Uint8List? coverBytes;
      String? coverExt;
      var coverIsFront = false;

      while (pos + 4 <= fileLen) {
        final blockHdr = await readFileSlice(raf, pos, 4, fileLength: fileLen);
        if (blockHdr.length < 4) break;
        final isLast = (blockHdr[0] & 0x80) != 0;
        final blockType = blockHdr[0] & 0x7F;
        final blockLen =
            (blockHdr[1] << 16) | (blockHdr[2] << 8) | blockHdr[3];
        pos += 4;
        if (pos + blockLen > fileLen) break;

        if (blockType == 0 && blockLen >= 18) {
          // STREAMINFO
          final si = await readFileSlice(raf, pos, 18, fileLength: fileLen);
          final sampleRate =
              (si[10] << 12) | (si[11] << 4) | ((si[12] & 0xF0) >> 4);
          final totalSamples = ((si[13] & 0x0F) << 32) |
              (si[14] << 24) |
              (si[15] << 16) |
              (si[16] << 8) |
              si[17];
          if (sampleRate > 0 && totalSamples > 0) {
            durationMs = ((totalSamples * 1000) / sampleRate).round();
          }
        } else if (blockType == 4) {
          final vc = await readFileSlice(
            raf,
            pos,
            blockLen.clamp(0, 4 * 1024 * 1024),
            fileLength: fileLen,
          );
          _parseVorbisCommentBlock(vc, tags);
        } else if (blockType == 6 && !coverIsFront) {
          final pic = await readFileSlice(
            raf,
            pos,
            blockLen.clamp(0, 16 * 1024 * 1024),
            fileLength: fileLen,
          );
          final parsed = _parseFlacPictureBlock(pic);
          if (parsed != null && (coverBytes == null || parsed.$3 == 3)) {
            coverBytes = parsed.$1;
            coverExt = parsed.$2;
            coverIsFront = parsed.$3 == 3;
          }
        }

        pos += blockLen;
        if (isLast) break;
      }

      return _buildFromTags(
        tags: tags,
        durationMs: durationMs,
        coverBytes: coverBytes,
        coverExt: coverExt,
      );
    } finally {
      await raf.close();
    }
  }

  static Future<ExtractedAudioMetadata> parseOgg(String filePath) async {
    final raf = await File(filePath).open();
    try {
      final fileLen = await raf.length();
      var packets = <Uint8List>[];
      for (final cap in const [512 * 1024, 4 * 1024 * 1024, 16 * 1024 * 1024]) {
        final slice = await readFileSlice(
          raf,
          0,
          fileLen.clamp(0, cap),
          fileLength: fileLen,
        );
        packets = _extractOggPackets(slice, maxPackets: 4);
        if (packets.length >= 2 || fileLen <= cap) break;
      }
      if (packets.isEmpty) return const ExtractedAudioMetadata();

      var sampleRate = 48000;
      var durationSampleBase = 48000;
      var opusPreSkip = 0;
      final tags = <String, String>{};
      Uint8List? coverBytes;
      String? coverExt;

      final first = packets.first;
      if (first.length >= 28 &&
          first[0] == 0x01 &&
          latin1.decode(Uint8List.sublistView(first, 1, 7),
                  allowInvalid: true) ==
              'vorbis') {
        // Vorbis identification header
        final c = ByteCursor(first, 12);
        sampleRate = c.readUint32LE();
        durationSampleBase = sampleRate > 0 ? sampleRate : 44100;
        if (packets.length >= 2) {
          final commentPkt = packets[1];
          if (commentPkt.length > 7 &&
              commentPkt[0] == 0x03 &&
              latin1.decode(Uint8List.sublistView(commentPkt, 1, 7),
                      allowInvalid: true) ==
                  'vorbis') {
            _parseVorbisCommentBlock(
              Uint8List.sublistView(commentPkt, 7),
              tags,
            );
          }
        }
      } else if (first.length >= 19 &&
          latin1.decode(Uint8List.sublistView(first, 0, 8),
                  allowInvalid: true) ==
              'OpusHead') {
        durationSampleBase = 48000;
        opusPreSkip = first[10] | (first[11] << 8);
        if (packets.length >= 2) {
          final opusTags = packets[1];
          if (opusTags.length > 8 &&
              latin1.decode(Uint8List.sublistView(opusTags, 0, 8),
                      allowInvalid: true) ==
                  'OpusTags') {
            _parseVorbisCommentBlock(
              Uint8List.sublistView(opusTags, 8),
              tags,
            );
          }
        }
      }

      if (tags.containsKey('METADATA_BLOCK_PICTURE')) {
        try {
          final rawPic = base64Decode(tags['METADATA_BLOCK_PICTURE']!);
          final parsed = _parseFlacPictureBlock(rawPic);
          if (parsed != null) {
            coverBytes = parsed.$1;
            coverExt = parsed.$2;
          }
        } catch (e) {
          vlog('scan', 'Ignored malformed embedded cover in $filePath', e);
        }
      }

      // Read last 64KB for last OggS granule position.
      final tailStart = (fileLen - 65536).clamp(0, fileLen);
      final tailBytes = await readFileSlice(
        raf,
        tailStart,
        fileLen - tailStart,
        fileLength: fileLen,
      );
      final lastGranule = _findLastOggGranule(tailBytes);
      final effectiveSamples =
          (lastGranule - opusPreSkip).clamp(0, lastGranule);
      final durationMs = effectiveSamples > 0 && durationSampleBase > 0
          ? ((effectiveSamples * 1000) / durationSampleBase).round()
          : 0;

      return _buildFromTags(
        tags: tags,
        durationMs: durationMs,
        coverBytes: coverBytes,
        coverExt: coverExt,
      );
    } finally {
      await raf.close();
    }
  }

  static void _parseVorbisCommentBlock(
    Uint8List block,
    Map<String, String> outTags,
  ) {
    final c = ByteCursor(block);
    final vendorLen = c.readUint32LE();
    if (vendorLen < 0 || vendorLen > c.remaining) return;
    c.offset += vendorLen;
    final commentCount = c.readUint32LE();
    for (var i = 0; i < commentCount && !c.isAtEnd; i++) {
      final len = c.readUint32LE();
      if (len < 0 || len > c.remaining) break;
      final entry = utf8.decode(c.readBytes(len), allowMalformed: true);
      final eq = entry.indexOf('=');
      if (eq > 0) {
        final key = entry.substring(0, eq).toUpperCase();
        final value = entry.substring(eq + 1).trim();
        outTags.putIfAbsent(key, () => value);
      }
    }
  }

  static (Uint8List, String, int)? _parseFlacPictureBlock(Uint8List block) {
    final c = ByteCursor(block);
    if (c.remaining < 32) return null;
    final picType = c.readUint32BE();
    final mimeLen = c.readUint32BE();
    if (mimeLen < 0 || mimeLen > c.remaining) return null;
    final mime = c.readAscii(mimeLen);
    final descLen = c.readUint32BE();
    if (descLen < 0 || descLen > c.remaining) return null;
    c.offset += descLen;
    if (c.remaining < 20) return null;
    c.offset += 16; // width, height, depth, colors
    final dataLen = c.readUint32BE();
    if (dataLen <= 0 || dataLen > c.remaining) return null;
    final bytes = Uint8List.fromList(c.readBytes(dataLen));
    final ext = imageExtensionFromMimeOrBytes(mime, bytes);
    return (bytes, ext, picType);
  }

  static List<Uint8List> _extractOggPackets(
    Uint8List bytes, {
    required int maxPackets,
  }) {
    final packets = <Uint8List>[];
    final currentPacket = BytesBuilder();
    var pos = 0;

    while (pos + 27 <= bytes.length && packets.length < maxPackets) {
      if (bytes[pos] != 0x4F ||
          bytes[pos + 1] != 0x67 ||
          bytes[pos + 2] != 0x67 ||
          bytes[pos + 3] != 0x53) {
        pos++;
        continue;
      }
      final numSegments = bytes[pos + 26];
      if (pos + 27 + numSegments > bytes.length) break;
      final segTable =
          Uint8List.sublistView(bytes, pos + 27, pos + 27 + numSegments);
      var dataPos = pos + 27 + numSegments;

      for (final segLen in segTable) {
        if (dataPos + segLen > bytes.length) break;
        currentPacket.add(Uint8List.sublistView(bytes, dataPos, dataPos + segLen));
        dataPos += segLen;
        if (segLen < 255) {
          packets.add(currentPacket.takeBytes());
          if (packets.length >= maxPackets) break;
        }
      }
      pos = dataPos;
    }
    return packets;
  }

  static int _findLastOggGranule(Uint8List bytes) {
    var lastGranule = 0;
    for (var i = bytes.length - 27; i >= 0; i--) {
      if (bytes[i] == 0x4F &&
          bytes[i + 1] == 0x67 &&
          bytes[i + 2] == 0x67 &&
          bytes[i + 3] == 0x53) {
        final c = ByteCursor(bytes, i + 6);
        final granule = c.readUint64LE();
        if (granule > 0 && granule < (1 << 50)) {
          lastGranule = granule;
          break;
        }
      }
    }
    return lastGranule;
  }

  static ExtractedAudioMetadata _buildFromTags({
    required Map<String, String> tags,
    required int durationMs,
    Uint8List? coverBytes,
    String? coverExt,
  }) {
    // Parse Vorbis chapter comments: CHAPTER001=00:00:00.000, CHAPTER001NAME=...
    final chapterStarts = <int, int>{};
    final chapterNames = <int, String>{};

    String? albumArtist = tags['ALBUMARTIST'] ?? tags['ALBUM ARTIST'];
    String? narrator;
    String? seriesName;
    String? seriesIndex;

    for (final entry in tags.entries) {
      final mStart = _chapStartRe.firstMatch(entry.key);
      if (mStart != null) {
        final key = int.tryParse(mStart.group(1)!);
        final ms = _parseChapterTimeMs(entry.value);
        if (key != null && ms != null) chapterStarts[key] = ms;
        continue;
      }
      final mName = _chapNameRe.firstMatch(entry.key);
      if (mName != null) {
        final key = int.tryParse(mName.group(1)!);
        if (key != null) chapterNames[key] = entry.value;
        continue;
      }
      applyCustomTag(
        entry.key,
        entry.value,
        onNarrator: (v) => narrator ??= v,
        onAuthor: (v) => albumArtist ??= v,
        onSeriesName: (v) => seriesName ??= v,
        onSeriesIndex: (v) => seriesIndex ??= v,
      );
    }

    final sortedKeys = chapterStarts.keys.toList()..sort();
    final rawChapters = <(int startMs, String title)>[
      for (var i = 0; i < sortedKeys.length; i++)
        (
          chapterStarts[sortedKeys[i]]!,
          chapterNames[sortedKeys[i]]?.isNotEmpty == true
              ? chapterNames[sortedKeys[i]]!
              : 'Chapter ${i + 1}',
        ),
    ];

    return ExtractedAudioMetadata(
      title: tags['TITLE'],
      album: tags['ALBUM'],
      artist: tags['ARTIST'],
      albumArtist: albumArtist,
      composer: tags['COMPOSER'],
      narrator: narrator,
      seriesName: seriesName,
      seriesIndex: seriesIndex,
      trackNumber: parseLeadingNumber(tags['TRACKNUMBER']),
      discNumber: parseLeadingNumber(tags['DISCNUMBER']),
      durationMs: durationMs,
      coverBytes: coverBytes,
      coverExtension: coverExt,
      chapters: finalizeChapterDurations(rawChapters, durationMs),
    );
  }

  static int? _parseChapterTimeMs(String raw) {
    final m = _chapTimeRe.firstMatch(raw.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    final sec = int.parse(m.group(3)!);
    final msRaw = m.group(4) ?? '0';
    final ms = int.parse(msRaw.padRight(3, '0'));
    return ((h * 3600 + min * 60 + sec) * 1000) + ms;
  }
}
