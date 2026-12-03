import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'parser_utils.dart';

class VorbisFlacParser {
  static Future<ExtractedAudioMetadata> parseFlac(String filePath) async {
    final raf = await File(filePath).open();
    try {
      final fileLen = await raf.length();
      final magic = await readFileSlice(raf, 0, 4);
      if (magic.length < 4 ||
          latin1.decode(magic, allowInvalid: true) != 'fLaC') {
        return const ExtractedAudioMetadata();
      }

      var pos = 4;
      var durationMs = 0;
      final tags = <String, String>{};
      Uint8List? coverBytes;
      String? coverExt;

      while (pos + 4 <= fileLen) {
        final blockHdr = await readFileSlice(raf, pos, 4);
        if (blockHdr.length < 4) break;
        final isLast = (blockHdr[0] & 0x80) != 0;
        final blockType = blockHdr[0] & 0x7F;
        final blockLen =
            (blockHdr[1] << 16) | (blockHdr[2] << 8) | blockHdr[3];
        pos += 4;
        if (pos + blockLen > fileLen) break;

        if (blockType == 0 && blockLen >= 18) {
          // STREAMINFO
          final si = await readFileSlice(raf, pos, 18);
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
          );
          _parseVorbisCommentBlock(vc, tags);
        } else if (blockType == 6 && coverBytes == null) {
          final pic = await readFileSlice(
            raf,
            pos,
            blockLen.clamp(0, 16 * 1024 * 1024),
          );
          final parsed = _parseFlacPictureBlock(pic);
          if (parsed != null) {
            coverBytes = parsed.$1;
            coverExt = parsed.$2;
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
      final headBytes = await readFileSlice(
        raf,
        0,
        fileLen.clamp(0, 512 * 1024),
      );
      var packets = _extractOggPackets(headBytes, maxPackets: 4);
      if (packets.length < 2 && fileLen > 512 * 1024) {
        final largerHead = await readFileSlice(
          raf,
          0,
          fileLen.clamp(0, 4 * 1024 * 1024),
        );
        packets = _extractOggPackets(largerHead, maxPackets: 4);
      }
      if (packets.isEmpty) return const ExtractedAudioMetadata();

      var sampleRate = 48000;
      var durationSampleBase = 48000;
      final tags = <String, String>{};
      Uint8List? coverBytes;
      String? coverExt;

      final first = packets.first;
      if (first.length >= 28 &&
          first[0] == 0x01 &&
          latin1.decode(first.sublist(1, 7), allowInvalid: true) == 'vorbis') {
        // Vorbis identification header
        final c = ByteCursor(first, 12);
        sampleRate = c.readUint32LE();
        durationSampleBase = sampleRate > 0 ? sampleRate : 44100;
        if (packets.length >= 2) {
          final commentPkt = packets[1];
          if (commentPkt.length > 7 &&
              commentPkt[0] == 0x03 &&
              latin1.decode(commentPkt.sublist(1, 7), allowInvalid: true) ==
                  'vorbis') {
            _parseVorbisCommentBlock(
              Uint8List.sublistView(commentPkt, 7),
              tags,
            );
          }
        }
      } else if (first.length >= 19 &&
          latin1.decode(first.sublist(0, 8), allowInvalid: true) == 'OpusHead') {
        durationSampleBase = 48000;
        if (packets.length >= 2) {
          final opusTags = packets[1];
          if (opusTags.length > 8 &&
              latin1.decode(opusTags.sublist(0, 8), allowInvalid: true) ==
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
        } catch (_) {}
      }

      // Read last 64KB for last OggS granule position.
      final tailStart = (fileLen - 65536).clamp(0, fileLen);
      final tailBytes = await readFileSlice(raf, tailStart, fileLen - tailStart);
      final lastGranule = _findLastOggGranule(tailBytes);
      final durationMs = lastGranule > 0 && durationSampleBase > 0
          ? ((lastGranule * 1000) / durationSampleBase).round()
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

  static (Uint8List, String)? _parseFlacPictureBlock(Uint8List block) {
    final c = ByteCursor(block);
    if (c.remaining < 32) return null;
    c.readUint32BE(); // picture type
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
    final ext = imageExtensionFromMimeOrBytes(mime, bytes) ?? 'jpg';
    return (bytes, ext);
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
      final segTable = bytes.sublist(pos + 27, pos + 27 + numSegments);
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
    final chapterStarts = <String, int>{};
    final chapterNames = <String, String>{};
    final chapStartRe = RegExp(r'^CHAPTER(\d+)$');
    final chapNameRe = RegExp(r'^CHAPTER(\d+)NAME$');

    for (final entry in tags.entries) {
      final mStart = chapStartRe.firstMatch(entry.key);
      if (mStart != null) {
        final ms = _parseChapterTimeMs(entry.value);
        if (ms != null) chapterStarts[mStart.group(1)!] = ms;
      }
      final mName = chapNameRe.firstMatch(entry.key);
      if (mName != null) {
        chapterNames[mName.group(1)!] = entry.value;
      }
    }

    final sortedKeys = chapterStarts.keys.toList()
      ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));

    final chapters = <ExtractedChapter>[];
    for (var i = 0; i < sortedKeys.length; i++) {
      final key = sortedKeys[i];
      final startMs = chapterStarts[key]!;
      final nextStart = i + 1 < sortedKeys.length
          ? chapterStarts[sortedKeys[i + 1]]!
          : durationMs;
      final dur = (nextStart - startMs).clamp(0, 1 << 30);
      chapters.add(
        ExtractedChapter(
          title: chapterNames[key]?.isNotEmpty == true
              ? chapterNames[key]!
              : 'Chapter ${i + 1}',
          startOffsetMs: startMs,
          durationMs: dur,
        ),
      );
    }

    return ExtractedAudioMetadata(
      title: tags['TITLE'],
      album: tags['ALBUM'],
      artist: tags['ARTIST'],
      albumArtist: tags['ALBUMARTIST'] ?? tags['ALBUM ARTIST'] ?? tags['AUTHOR'],
      composer: tags['COMPOSER'],
      narrator: tags['NARRATOR'] ?? tags['READER'] ?? tags['READ BY'],
      trackNumber: parseLeadingNumber(tags['TRACKNUMBER']),
      discNumber: parseLeadingNumber(tags['DISCNUMBER']),
      durationMs: durationMs,
      coverBytes: coverBytes,
      coverExtension: coverExt,
      chapters: chapters,
    );
  }

  static int? _parseChapterTimeMs(String raw) {
    final m = RegExp(r'^(\d+):(\d{2}):(\d{2})(?:[.,](\d{1,3}))?$')
        .firstMatch(raw.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    final sec = int.parse(m.group(3)!);
    final msRaw = m.group(4) ?? '0';
    final ms = int.parse(msRaw.padRight(3, '0'));
    return ((h * 3600 + min * 60 + sec) * 1000) + ms;
  }
}
