import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'parser_utils.dart';

class Id3Parser {
  static Future<ExtractedAudioMetadata> parseFile(String filePath) async {
    final file = File(filePath);
    final raf = await file.open();
    try {
      final fileLen = await raf.length();
      final header = await readFileSlice(raf, 0, 10, fileLength: fileLen);
      var tagEndOffset = 0;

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
      int durationMs = 0;
      Uint8List? coverBytes;
      String? coverExt;
      var coverIsFront = false;
      final chapters = <ExtractedChapter>[];

      void applyUserText((String, String)? pair) {
        if (pair == null) return;
        applyCustomTag(
          pair.$1,
          pair.$2,
          onNarrator: (v) => narrator ??= v,
          onAuthor: (v) => albumArtist ??= v,
          onSeriesName: (v) => seriesName ??= v,
          onSeriesIndex: (v) => seriesIndex ??= v,
        );
      }

      if (header.length == 10 &&
          header[0] == 0x49 &&
          header[1] == 0x44 &&
          header[2] == 0x33) {
        final majorVersion = header[3];
        final flags = header[5];
        final tagSize = decodeSynchsafe32(header, 6);
        final hasFooter = majorVersion >= 4 && (flags & 0x10) != 0;
        tagEndOffset = 10 + tagSize + (hasFooter ? 10 : 0);
        final safeTagBytes = await readFileSlice(
          raf,
          10,
          tagSize.clamp(0, 32 * 1024 * 1024),
          fileLength: fileLen,
        );

        var body = safeTagBytes;
        if ((flags & 0x80) != 0 && majorVersion < 4) {
          body = _removeUnsync(body);
        }

        var pos = 0;
        if ((flags & 0x40) != 0 && body.length >= 4) {
          // Extended header
          final extSize = majorVersion >= 4
              ? decodeSynchsafe32(body, 0)
              : readUint32BEAt(body, 0);
          pos += majorVersion >= 4 ? extSize : (extSize + 4);
        }

        while (pos < body.length) {
          if (majorVersion == 2) {
            if (pos + 6 > body.length || body[pos] == 0) break;
            final frameId = latin1.decode(Uint8List.sublistView(body, pos, pos + 3));
            final frameSize = (body[pos + 3] << 16) |
                (body[pos + 4] << 8) |
                body[pos + 5];
            pos += 6;
            if (frameSize <= 0 || pos + frameSize > body.length) break;
            final payload = Uint8List.sublistView(body, pos, pos + frameSize);
            pos += frameSize;

            switch (frameId) {
              case 'TT2':
                title ??= _readTextFrame(payload);
                break;
              case 'TAL':
                album ??= _readTextFrame(payload);
                break;
              case 'TP1':
                artist ??= _readTextFrame(payload);
                break;
              case 'TP2':
                albumArtist ??= _readTextFrame(payload);
                break;
              case 'TCM':
                composer ??= _readTextFrame(payload);
                break;
              case 'TXX':
                applyUserText(_readUserTextFrame(payload));
                break;
              case 'TRK':
                trackNumber ??= parseLeadingNumber(_readTextFrame(payload));
                break;
              case 'TPA':
                discNumber ??= parseLeadingNumber(_readTextFrame(payload));
                break;
              case 'TLE':
                final parsed = int.tryParse(_readTextFrame(payload));
                if (parsed != null && parsed > 0) durationMs = parsed;
                break;
              case 'PIC':
                if (!coverIsFront) {
                  final pic = _readPicV22(payload);
                  if (pic != null && (coverBytes == null || pic.$3 == 3)) {
                    coverBytes = pic.$1;
                    coverExt = pic.$2;
                    coverIsFront = pic.$3 == 3;
                  }
                }
                break;
            }
          } else {
            if (pos + 10 > body.length || body[pos] == 0) break;
            final frameId = latin1.decode(
              Uint8List.sublistView(body, pos, pos + 4),
              allowInvalid: true,
            );
            final frameSize = majorVersion >= 4
                ? decodeSynchsafe32(body, pos + 4)
                : readUint32BEAt(body, pos + 4);
            final frameFlags2 = body[pos + 9];
            pos += 10;
            if (frameSize <= 0 || pos + frameSize > body.length) break;

            var payload = Uint8List.sublistView(body, pos, pos + frameSize);
            pos += frameSize;
            if (majorVersion >= 4 &&
                ((flags & 0x80) != 0 || (frameFlags2 & 0x02) != 0)) {
              payload = _removeUnsync(payload);
            }
            if (majorVersion >= 4 &&
                (frameFlags2 & 0x01) != 0 &&
                payload.length >= 4) {
              // Skip ID3v2.4 Data Length Indicator before frame payload.
              payload = Uint8List.sublistView(payload, 4);
            }

            switch (frameId) {
              case 'TIT2':
                title ??= _readTextFrame(payload);
                break;
              case 'TALB':
                album ??= _readTextFrame(payload);
                break;
              case 'TPE1':
                artist ??= _readTextFrame(payload);
                break;
              case 'TPE2':
                albumArtist ??= _readTextFrame(payload);
                break;
              case 'TCOM':
                composer ??= _readTextFrame(payload);
                break;
              case 'TXXX':
                applyUserText(_readUserTextFrame(payload));
                break;
              case 'TRCK':
                trackNumber ??= parseLeadingNumber(_readTextFrame(payload));
                break;
              case 'TPOS':
                discNumber ??= parseLeadingNumber(_readTextFrame(payload));
                break;
              case 'TLEN':
                final parsed = int.tryParse(_readTextFrame(payload));
                if (parsed != null && parsed > 0) durationMs = parsed;
                break;
              case 'APIC':
                if (!coverIsFront) {
                  final pic = _readApic(payload);
                  if (pic != null && (coverBytes == null || pic.$3 == 3)) {
                    coverBytes = pic.$1;
                    coverExt = pic.$2;
                    coverIsFront = pic.$3 == 3;
                  }
                }
                break;
              case 'CHAP':
                final ch = _readChapFrame(payload, majorVersion);
                if (ch != null) chapters.add(ch);
                break;
            }
          }
        }
      }

      // ID3v1 fallback from tail of file.
      if (fileLen >= 128 &&
          (title == null || album == null || artist == null)) {
        final tail = await readFileSlice(
          raf,
          fileLen - 128,
          128,
          fileLength: fileLen,
        );
        if (tail.length == 128 &&
            tail[0] == 0x54 &&
            tail[1] == 0x41 &&
            tail[2] == 0x47) {
          String readV1(int s, int l) => latin1
              .decode(Uint8List.sublistView(tail, s, s + l), allowInvalid: true)
              .replaceAll('\u0000', '')
              .trim();
          final v1Title = readV1(3, 30);
          final v1Artist = readV1(33, 30);
          final v1Album = readV1(63, 30);
          if (title == null && v1Title.isNotEmpty) title = v1Title;
          if (artist == null && v1Artist.isNotEmpty) artist = v1Artist;
          if (album == null && v1Album.isNotEmpty) album = v1Album;
          if (trackNumber == null && tail[125] == 0 && tail[126] > 0) {
            trackNumber = tail[126];
          }
        }
      }

      // Estimate MP3 duration from MPEG frames when TLEN is missing.
      if (durationMs <= 0) {
        durationMs = await _estimateMp3DurationMs(
          raf,
          tagEndOffset,
          fileLen,
        );
      }

      chapters.sort((a, b) => a.startOffsetMs.compareTo(b.startOffsetMs));
      final normalizedChapters = <ExtractedChapter>[];
      for (var i = 0; i < chapters.length; i++) {
        final c = chapters[i];
        var dur = c.durationMs;
        if (dur <= 0) {
          final nextStart = i + 1 < chapters.length
              ? chapters[i + 1].startOffsetMs
              : durationMs;
          dur = (nextStart - c.startOffsetMs).clamp(0, 1 << 30);
        }
        normalizedChapters.add(
          ExtractedChapter(
            title: c.title,
            startOffsetMs: c.startOffsetMs,
            durationMs: dur,
          ),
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
        chapters: normalizedChapters,
      );
    } finally {
      await raf.close();
    }
  }

  static Uint8List _removeUnsync(Uint8List src) {
    final out = Uint8List(src.length);
    var writeIdx = 0;
    for (var i = 0; i < src.length; i++) {
      out[writeIdx++] = src[i];
      if (src[i] == 0xFF && i + 1 < src.length && src[i + 1] == 0x00) {
        i++;
      }
    }
    return Uint8List.sublistView(out, 0, writeIdx);
  }

  static String _readTextFrame(Uint8List payload) {
    if (payload.isEmpty) return '';
    return decodeId3Text(payload[0], Uint8List.sublistView(payload, 1));
  }

  /// Returns `(endOffsetOfText, byteLengthOfTerminator)` or `null` if missing.
  static (int end, int termLen)? _findNullTerminator(
    Uint8List data,
    int start,
    int encoding,
  ) {
    final isUtf16 = encoding == 1 || encoding == 2;
    var pos = start;
    if (isUtf16) {
      while (pos + 1 < data.length &&
          !(data[pos] == 0 && data[pos + 1] == 0)) {
        pos += 2;
      }
      return pos + 1 < data.length ? (pos, 2) : null;
    }
    while (pos < data.length && data[pos] != 0) {
      pos++;
    }
    return pos < data.length ? (pos, 1) : null;
  }

  static (String, String)? _readUserTextFrame(Uint8List payload) {
    if (payload.length < 2) return null;
    final encoding = payload[0];
    final term = _findNullTerminator(payload, 1, encoding);
    if (term == null) return null;
    final desc =
        decodeId3Text(encoding, Uint8List.sublistView(payload, 1, term.$1));
    final valueStart = term.$1 + term.$2;
    if (valueStart >= payload.length) return null;
    final val =
        decodeId3Text(encoding, Uint8List.sublistView(payload, valueStart));
    if (val.isEmpty) return null;
    return (desc, val);
  }

  static (Uint8List, String, int)? _finishPictureFrame(
    Uint8List payload,
    int descStart,
    int encoding,
    String mimeOrFormat,
    int picType,
  ) {
    final term = _findNullTerminator(payload, descStart, encoding);
    final imgStart = term != null ? term.$1 + term.$2 : payload.length;
    if (imgStart >= payload.length) return null;
    final bytes = Uint8List.sublistView(payload, imgStart);
    if (bytes.isEmpty) return null;
    final ext = imageExtensionFromMimeOrBytes(mimeOrFormat, bytes);
    return (Uint8List.fromList(bytes), ext, picType);
  }

  static (Uint8List, String, int)? _readApic(Uint8List payload) {
    if (payload.length < 4) return null;
    final encoding = payload[0];
    final mimeEnd = _findNullTerminator(payload, 1, 0);
    if (mimeEnd == null) return null;
    final mime = latin1.decode(
      Uint8List.sublistView(payload, 1, mimeEnd.$1),
      allowInvalid: true,
    );
    final picTypeIdx = mimeEnd.$1 + 1;
    if (picTypeIdx >= payload.length) return null;
    return _finishPictureFrame(
      payload,
      picTypeIdx + 1,
      encoding,
      mime,
      payload[picTypeIdx],
    );
  }

  static (Uint8List, String, int)? _readPicV22(Uint8List payload) {
    if (payload.length < 6) return null;
    final encoding = payload[0];
    final format = latin1.decode(
      Uint8List.sublistView(payload, 1, 4),
      allowInvalid: true,
    );
    return _finishPictureFrame(payload, 5, encoding, format, payload[4]);
  }

  static ExtractedChapter? _readChapFrame(Uint8List payload, int majorVersion) {
    final elemEnd = _findNullTerminator(payload, 0, 0);
    if (elemEnd == null) return null;
    final elementId = latin1.decode(
      Uint8List.sublistView(payload, 0, elemEnd.$1),
      allowInvalid: true,
    );
    var i = elemEnd.$1 + 1;
    if (i + 16 > payload.length) return null;

    final startMs = readUint32BEAt(payload, i);
    final endMs = readUint32BEAt(payload, i + 4);
    i += 16; // startTime(4), endTime(4), startOffset(4), endOffset(4)

    String? chapterTitle;
    while (i + 10 <= payload.length) {
      if (payload[i] == 0) break;
      final subId = latin1.decode(
        Uint8List.sublistView(payload, i, i + 4),
        allowInvalid: true,
      );
      final subSize = majorVersion >= 4
          ? decodeSynchsafe32(payload, i + 4)
          : readUint32BEAt(payload, i + 4);
      i += 10;
      if (subSize <= 0 || i + subSize > payload.length) break;
      final subPayload = Uint8List.sublistView(payload, i, i + subSize);
      i += subSize;
      if (subId == 'TIT2') {
        chapterTitle = _readTextFrame(subPayload);
        break;
      }
    }

    final durationMs =
        (endMs != 0xFFFFFFFF && endMs > startMs) ? endMs - startMs : 0;
    return ExtractedChapter(
      title: (chapterTitle != null && chapterTitle.isNotEmpty)
          ? chapterTitle
          : (elementId.isNotEmpty ? elementId : 'Chapter'),
      startOffsetMs: startMs,
      durationMs: durationMs,
    );
  }

  static Future<int> _estimateMp3DurationMs(
    RandomAccessFile raf,
    int audioStartOffset,
    int fileLen,
  ) async {
    final probe = await readFileSlice(
      raf,
      audioStartOffset,
      16384,
      fileLength: fileLen,
    );
    if (probe.length < 4) return 0;

    const mpeg1Bitrates = [
      0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0
    ];
    const mpeg2Bitrates = [
      0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0
    ];
    const sampleRatesMpeg1 = [44100, 48000, 32000];
    const sampleRatesMpeg2 = [22050, 24000, 16000];
    const sampleRatesMpeg25 = [11025, 12000, 8000];

    int? firstCandidateDuration;
    for (var i = 0; i + 4 <= probe.length; i++) {
      if (probe[i] != 0xFF || (probe[i + 1] & 0xE0) != 0xE0) continue;

      final b1 = probe[i + 1];
      final b2 = probe[i + 2];
      final b3 = probe[i + 3];

      final versionBits = (b1 >> 3) & 0x03; // 3=MPEG1, 2=MPEG2, 0=MPEG2.5
      final layerBits = (b1 >> 1) & 0x03; // 1=Layer III
      final bitrateIdx = (b2 >> 4) & 0x0F;
      final sampleRateIdx = (b2 >> 2) & 0x03;
      final padding = (b2 >> 1) & 0x01;
      final channelMode = (b3 >> 6) & 0x03;

      if (versionBits == 1 ||
          layerBits != 1 ||
          bitrateIdx == 0 ||
          bitrateIdx == 15 ||
          sampleRateIdx == 3) {
        continue;
      }

      final isMpeg1 = versionBits == 3;
      final bitrateKbps =
          isMpeg1 ? mpeg1Bitrates[bitrateIdx] : mpeg2Bitrates[bitrateIdx];
      final sampleRate = switch (versionBits) {
        3 => sampleRatesMpeg1[sampleRateIdx],
        2 => sampleRatesMpeg2[sampleRateIdx],
        _ => sampleRatesMpeg25[sampleRateIdx],
      };
      final samplesPerFrame = isMpeg1 ? 1152 : 576;

      // Check for Xing / Info VBR header.
      final sideInfoSize = isMpeg1
          ? (channelMode == 3 ? 17 : 32)
          : (channelMode == 3 ? 9 : 17);
      final xingPos = i + 4 + sideInfoSize;
      if (xingPos + 12 <= probe.length) {
        final tag = latin1.decode(
          Uint8List.sublistView(probe, xingPos, xingPos + 4),
          allowInvalid: true,
        );
        if (tag == 'Xing' || tag == 'Info') {
          final xingFlags = readUint32BEAt(probe, xingPos + 4);
          if ((xingFlags & 0x01) != 0) {
            final totalFrames = readUint32BEAt(probe, xingPos + 8);
            if (totalFrames > 0) {
              return ((totalFrames * samplesPerFrame * 1000) / sampleRate)
                  .round();
            }
          }
          if ((xingFlags & 0x02) != 0 && bitrateKbps > 0) {
            final bytesOffset =
                (xingFlags & 0x01) != 0 ? xingPos + 12 : xingPos + 8;
            if (bytesOffset + 4 <= probe.length) {
              final totalBytes = readUint32BEAt(probe, bytesOffset);
              if (totalBytes > 0) {
                return ((totalBytes * 8) / bitrateKbps).round();
              }
            }
          }
        }
      }

      // Check for VBRI header.
      final vbriPos = i + 4 + 32;
      if (vbriPos + 18 <= probe.length) {
        final tag = latin1.decode(
          Uint8List.sublistView(probe, vbriPos, vbriPos + 4),
          allowInvalid: true,
        );
        if (tag == 'VBRI') {
          final totalFrames = readUint32BEAt(probe, vbriPos + 14);
          if (totalFrames > 0) {
            return ((totalFrames * samplesPerFrame * 1000) / sampleRate)
                .round();
          }
        }
      }

      // Fallback CBR estimation; verify a consecutive MPEG frame when within probe.
      final audioBytes = (fileLen - audioStartOffset - i).clamp(0, fileLen);
      if (bitrateKbps > 0 && audioBytes > 0) {
        final estMs = ((audioBytes * 8) / bitrateKbps).round();
        firstCandidateDuration ??= estMs;
        final frameLen =
            ((isMpeg1 ? 144 : 72) * bitrateKbps * 1000) ~/ sampleRate + padding;
        final nextPos = i + frameLen;
        if (frameLen >= 4 && nextPos + 4 <= probe.length) {
          if (probe[nextPos] == 0xFF && (probe[nextPos + 1] & 0xE0) == 0xE0) {
            return estMs;
          }
          continue;
        }
        return estMs;
      }
      break;
    }
    return firstCandidateDuration ?? 0;
  }
}
