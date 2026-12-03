import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class ExtractedChapter {
  const ExtractedChapter({
    required this.title,
    required this.startOffsetMs,
    required this.durationMs,
  });

  final String title;
  final int startOffsetMs;
  final int durationMs;
}

class ExtractedAudioMetadata {
  const ExtractedAudioMetadata({
    this.title,
    this.album,
    this.artist,
    this.albumArtist,
    this.composer,
    this.narrator,
    this.trackNumber,
    this.discNumber,
    this.durationMs = 0,
    this.coverBytes,
    this.coverExtension,
    this.chapters = const [],
  });

  final String? title;
  final String? album;
  final String? artist;
  final String? albumArtist;
  final String? composer;
  final String? narrator;
  final int? trackNumber;
  final int? discNumber;
  final int durationMs;
  final Uint8List? coverBytes;
  final String? coverExtension;
  final List<ExtractedChapter> chapters;
}

/// Safe byte reading helpers for audio container parsing.
class ByteCursor {
  ByteCursor(this.bytes, [this.offset = 0]);

  final Uint8List bytes;
  int offset;

  int get remaining => bytes.length - offset;
  bool get isAtEnd => offset >= bytes.length;

  int readUint8() {
    if (offset >= bytes.length) return 0;
    return bytes[offset++];
  }

  int readUint16BE() {
    if (remaining < 2) {
      offset = bytes.length;
      return 0;
    }
    final v = (bytes[offset] << 8) | bytes[offset + 1];
    offset += 2;
    return v;
  }

  int readUint24BE() {
    if (remaining < 3) {
      offset = bytes.length;
      return 0;
    }
    final v =
        (bytes[offset] << 16) | (bytes[offset + 1] << 8) | bytes[offset + 2];
    offset += 3;
    return v;
  }

  int readUint32BE() {
    if (remaining < 4) {
      offset = bytes.length;
      return 0;
    }
    final v = (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    offset += 4;
    return v;
  }

  int readUint32LE() {
    if (remaining < 4) {
      offset = bytes.length;
      return 0;
    }
    final v = bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
    offset += 4;
    return v;
  }

  int readUint64BE() {
    if (remaining < 8) {
      offset = bytes.length;
      return 0;
    }
    final hi = readUint32BE();
    final lo = readUint32BE();
    return (hi << 32) | lo;
  }

  int readUint64LE() {
    if (remaining < 8) {
      offset = bytes.length;
      return 0;
    }
    final lo = readUint32LE();
    final hi = readUint32LE();
    return (hi << 32) | lo;
  }

  Uint8List readBytes(int count) {
    final safeCount = count < 0
        ? 0
        : (count > remaining ? remaining : count);
    final slice = Uint8List.sublistView(bytes, offset, offset + safeCount);
    offset += safeCount;
    return slice;
  }

  String readAscii(int count) {
    final slice = readBytes(count);
    return latin1.decode(slice, allowInvalid: true);
  }
}

int decodeSynchsafe32(Uint8List b, int offset) {
  if (offset + 4 > b.length) return 0;
  return ((b[offset] & 0x7F) << 21) |
      ((b[offset + 1] & 0x7F) << 14) |
      ((b[offset + 2] & 0x7F) << 7) |
      (b[offset + 3] & 0x7F);
}

int readUint32BEAt(Uint8List b, int offset) {
  if (offset + 4 > b.length) return 0;
  return (b[offset] << 24) |
      (b[offset + 1] << 16) |
      (b[offset + 2] << 8) |
      b[offset + 3];
}

int readUint64BEAt(Uint8List b, int offset) {
  if (offset + 8 > b.length) return 0;
  final hi = readUint32BEAt(b, offset);
  final lo = readUint32BEAt(b, offset + 4);
  return (hi << 32) | lo;
}

String decodeId3Text(int encodingByte, Uint8List payload) {
  if (payload.isEmpty) return '';
  String decoded;
  switch (encodingByte) {
    case 0: // ISO-8859-1
      decoded = latin1.decode(payload, allowInvalid: true);
      break;
    case 1: // UTF-16 with BOM
      decoded = _decodeUtf16WithBom(payload);
      break;
    case 2: // UTF-16BE without BOM
      decoded = _decodeUtf16(payload, littleEndian: false);
      break;
    case 3: // UTF-8
    default:
      decoded = utf8.decode(payload, allowMalformed: true);
      break;
  }
  return decoded.replaceAll('\u0000', '').trim();
}

String _decodeUtf16WithBom(Uint8List data) {
  if (data.length < 2) return '';
  if (data[0] == 0xFF && data[1] == 0xFE) {
    return _decodeUtf16(Uint8List.sublistView(data, 2), littleEndian: true);
  }
  if (data[0] == 0xFE && data[1] == 0xFF) {
    return _decodeUtf16(Uint8List.sublistView(data, 2), littleEndian: false);
  }
  return _decodeUtf16(data, littleEndian: true);
}

String _decodeUtf16(Uint8List data, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = 0; i + 1 < data.length; i += 2) {
    final unit = littleEndian
        ? (data[i] | (data[i + 1] << 8))
        : ((data[i] << 8) | data[i + 1]);
    if (unit == 0) break;
    units.add(unit);
  }
  return String.fromCharCodes(units);
}

int? parseLeadingNumber(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final part = raw.trim().split('/').first.trim();
  return int.tryParse(part);
}

String? imageExtensionFromMimeOrBytes(String? mime, Uint8List bytes) {
  final lower = (mime ?? '').toLowerCase();
  if (lower.contains('png')) return 'png';
  if (lower.contains('webp')) return 'webp';
  if (lower.contains('jpeg') || lower.contains('jpg')) return 'jpg';
  if (bytes.length >= 4) {
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return 'jpg';
    }
    if (bytes.length >= 12 &&
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
      return 'webp';
    }
  }
  return 'jpg';
}

Future<Uint8List> readFileSlice(
  RandomAccessFile raf,
  int position,
  int length,
) async {
  final fileLen = await raf.length();
  if (position < 0 || position >= fileLen || length <= 0) {
    return Uint8List(0);
  }
  final toRead = position + length > fileLen ? fileLen - position : length;
  await raf.setPosition(position);
  return raf.read(toRead);
}
