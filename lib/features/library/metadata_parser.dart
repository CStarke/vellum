import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'parsers/id3_parser.dart';
import 'parsers/mp4_parser.dart';
import 'parsers/parser_utils.dart';
import 'parsers/vorbis_flac_parser.dart';

export 'parsers/cue_parser.dart';
export 'parsers/parser_utils.dart'
    show ExtractedAudioMetadata, ExtractedChapter;

class AudioMetadataParser {
  static const supportedExtensions = <String>{
    '.mp3',
    '.m4b',
    '.m4a',
    '.mp4',
    '.aac',
    '.flac',
    '.ogg',
    '.opus',
    '.wav',
    '.wma',
  };

  static bool isSupportedAudioFile(String filePath) {
    return supportedExtensions.contains(p.extension(filePath).toLowerCase());
  }

  static Future<ExtractedAudioMetadata> parseFile(String filePath) async {
    final ext = p.extension(filePath).toLowerCase();
    try {
      switch (ext) {
        case '.mp3':
          return await Id3Parser.parseFile(filePath);
        case '.m4b':
        case '.m4a':
        case '.mp4':
          return await Mp4Parser.parseFile(filePath);
        case '.flac':
          return await VorbisFlacParser.parseFlac(filePath);
        case '.ogg':
        case '.opus':
          return await VorbisFlacParser.parseOgg(filePath);
        case '.wav':
          return await _parseWav(filePath);
        default:
          return const ExtractedAudioMetadata();
      }
    } catch (_) {
      return const ExtractedAudioMetadata();
    }
  }

  static Future<ExtractedAudioMetadata> _parseWav(String filePath) async {
    final raf = await File(filePath).open();
    try {
      final fileLen = await raf.length();
      final header = await readFileSlice(raf, 0, 128, fileLength: fileLen);
      if (header.length < 44) return const ExtractedAudioMetadata();
      if (String.fromCharCodes(Uint8List.sublistView(header, 0, 4)) != 'RIFF' ||
          String.fromCharCodes(Uint8List.sublistView(header, 8, 12)) != 'WAVE') {
        return const ExtractedAudioMetadata();
      }
      var pos = 12;
      var byteRate = 0;
      var dataSize = 0;
      while (pos + 8 <= fileLen) {
        final chunkHdr = await readFileSlice(raf, pos, 8, fileLength: fileLen);
        if (chunkHdr.length < 8) break;
        final id = String.fromCharCodes(Uint8List.sublistView(chunkHdr, 0, 4));
        final size = chunkHdr[4] |
            (chunkHdr[5] << 8) |
            (chunkHdr[6] << 16) |
            (chunkHdr[7] << 24);
        if (id == 'fmt ' && size >= 16) {
          final fmt = await readFileSlice(raf, pos + 8, 16, fileLength: fileLen);
          if (fmt.length >= 12) {
            byteRate =
                fmt[8] | (fmt[9] << 8) | (fmt[10] << 16) | (fmt[11] << 24);
          }
        } else if (id == 'data') {
          dataSize = size;
          break;
        }
        if (size < 0) break;
        final nextPos = pos + 8 + size + (size.isOdd ? 1 : 0);
        if (nextPos <= pos) break;
        pos = nextPos;
      }
      final durationMs = (byteRate > 0 && dataSize > 0)
          ? ((dataSize * 1000) / byteRate).round()
          : 0;
      return ExtractedAudioMetadata(durationMs: durationMs);
    } finally {
      await raf.close();
    }
  }
}
