import 'dart:math' as math;

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import '../player/book_timeline.dart';

class RoomMember {
  const RoomMember({
    required this.clientId,
    required this.name,
    this.online = true,
  });

  final String clientId;
  final String name;
  final bool online;

  factory RoomMember.fromMap(Map<String, dynamic> map) => RoomMember(
        clientId: (map['clientId'] as String?) ?? '',
        name: (map['name'] as String?) ?? 'Listener',
        online: map['online'] != false,
      );
}

class RoomPlaybackState {
  const RoomPlaybackState({
    required this.seq,
    required this.bookTitle,
    required this.totalDurationMs,
    required this.playing,
    required this.globalPositionMs,
    required this.speed,
    required this.serverTimeMs,
    this.chapterIndex,
    this.chapterTitle,
    this.positionInChapterMs,
    this.chapterCount,
    this.updatedById,
    this.updatedByName,
    this.actionLabel,
  });

  final int seq;
  final String bookTitle;
  final int totalDurationMs;
  final bool playing;
  final int globalPositionMs;
  final double speed;
  final int serverTimeMs;
  final int? chapterIndex;
  final String? chapterTitle;
  final int? positionInChapterMs;

  /// Number of chapters in the sender's edition (null from older clients).
  final int? chapterCount;
  final String? updatedById;
  final String? updatedByName;
  final String? actionLabel;

  Map<String, dynamic> toPayload() => {
        'bookTitle': bookTitle,
        'totalDurationMs': totalDurationMs,
        'playing': playing,
        'globalPositionMs': globalPositionMs,
        'speed': speed,
        'chapterIndex': chapterIndex,
        'chapterTitle': chapterTitle,
        'positionInChapterMs': positionInChapterMs,
        'chapterCount': ?chapterCount,
      };

  factory RoomPlaybackState.fromMap(Map<String, dynamic> map) {
    return RoomPlaybackState(
      // `num` casts: the relay is JavaScript, so any number may arrive as a
      // double; `as int?` would throw on e.g. 1500.0.
      seq: (map['seq'] as num?)?.toInt() ?? 0,
      bookTitle: (map['bookTitle'] as String?) ?? '',
      totalDurationMs: (map['totalDurationMs'] as num?)?.toInt() ?? 0,
      playing: map['playing'] == true,
      globalPositionMs: (map['globalPositionMs'] as num?)?.toInt() ?? 0,
      speed: normalizePlaybackSpeed((map['speed'] as num?)?.toDouble() ?? 1.0),
      serverTimeMs: (map['serverTimeMs'] as num?)?.toInt() ?? 0,
      chapterIndex: (map['chapterIndex'] as num?)?.toInt(),
      chapterTitle: map['chapterTitle'] as String?,
      positionInChapterMs: (map['positionInChapterMs'] as num?)?.toInt(),
      chapterCount: (map['chapterCount'] as num?)?.toInt(),
      updatedById: map['updatedById'] as String?,
      updatedByName: map['updatedByName'] as String?,
      actionLabel: map['actionLabel'] as String?,
    );
  }
}

/// The Listening Party relay every room uses (`relay/`, on Cloudflare).
///
/// For testing against a local `tool/relay.dart`, build with
/// `--dart-define=VELLUM_RELAY_URL=ws://<ip>:<port>`.
const String defaultRelayUrl = String.fromEnvironment(
  'VELLUM_RELAY_URL',
  defaultValue: 'https://vellum-sync-relay.cjstar.workers.dev',
);

class ParsedRoomInvite {
  const ParsedRoomInvite({
    required this.roomCode,
    this.relayUrl,
  });

  final String roomCode;
  final String? relayUrl;
}

String? normalizeRoomCode(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
  if (cleaned.length < 4 || cleaned.length > 24) return null;
  return cleaned;
}

String generateRoomCode([math.Random? rng]) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final r = rng ?? math.Random.secure();
  return List.generate(6, (_) => alphabet[r.nextInt(alphabet.length)]).join();
}

/// Normalizes a relay base URL (`http/https/ws/wss`) to a
/// WebSocket URI targeting `/ws?room=...`.
Uri? buildRelayWebSocketUri(String rawRelayUrl, String roomCode) {
  final code = normalizeRoomCode(roomCode);
  if (code == null) return null;
  var trimmed = rawRelayUrl.trim();
  if (trimmed.isEmpty) return null;
  if (!trimmed.contains('://')) {
    trimmed = 'wss://$trimmed';
  }
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || parsed.host.isEmpty) return null;
  final wsScheme = switch (parsed.scheme.toLowerCase()) {
    'https' || 'wss' => 'wss',
    'http' || 'ws' => 'ws',
    _ => null,
  };
  if (wsScheme == null) return null;
  return Uri(
    scheme: wsScheme,
    host: parsed.host,
    port: parsed.hasPort ? parsed.port : null,
    path: '/ws',
    queryParameters: {'room': code},
  );
}

/// Builds a shareable invite link (`https://.../r/CODE` when a relay is set so
/// messaging apps make it clickable, or `vellum://listen?room=CODE`).
String buildInviteLink({
  required String roomCode,
  String? relayUrl,
}) {
  final wsUri = relayUrl == null ? null : buildRelayWebSocketUri(relayUrl, roomCode);
  if (wsUri != null && (wsUri.scheme == 'wss' || wsUri.scheme == 'ws')) {
    final httpScheme = wsUri.scheme == 'wss' ? 'https' : 'http';
    final httpUri = Uri(
      scheme: httpScheme,
      host: wsUri.host,
      port: wsUri.hasPort ? wsUri.port : null,
      path: '/r/$roomCode',
    );
    return httpUri.toString();
  }
  return 'vellum://listen?room=$roomCode';
}

/// Parses a pasted invite (`ABCD12`, `vellum://listen?room=...`, or
/// `https://worker.dev/r/ABCD12`) into room code + optional relay URL.
ParsedRoomInvite? parseRoomInvite(String rawInput) {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.scheme.isNotEmpty) {
    if (uri.scheme == 'vellum') {
      final code = normalizeRoomCode(
        uri.queryParameters['room'] ??
            (uri.pathSegments.isNotEmpty ? uri.pathSegments.last : null),
      );
      if (code == null) return null;
      return ParsedRoomInvite(
        roomCode: code,
        relayUrl: uri.queryParameters['relay']?.trim(),
      );
    }
    if ((uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty) {
      String? rawCode = uri.queryParameters['room'];
      if (rawCode == null &&
          uri.pathSegments.length >= 2 &&
          uri.pathSegments.first == 'r') {
        rawCode = uri.pathSegments[1];
      }
      final code = normalizeRoomCode(rawCode);
      if (code == null) return null;
      final wsOrigin = Uri(
        scheme: uri.scheme == 'https' ? 'wss' : 'ws',
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
      ).toString();
      return ParsedRoomInvite(roomCode: code, relayUrl: wsOrigin);
    }
  }

  final directCode = normalizeRoomCode(trimmed);
  if (directCode == null) return null;
  return ParsedRoomInvite(roomCode: directCode);
}

int projectRoomPositionMs(
  RoomPlaybackState state, {
  required int nowEpochMs,
  required int clockOffsetMs,
}) {
  if (!state.playing || state.serverTimeMs <= 0) {
    return math.max(0, state.globalPositionMs);
  }
  final elapsedMs = (nowEpochMs + clockOffsetMs - state.serverTimeMs)
      .clamp(0, 6 * 3600 * 1000);
  return math.max(0, state.globalPositionMs + (elapsedMs * state.speed).round());
}

final RegExp _leadingDigitsRe = RegExp(r'^\d{1,4}[\s._-]+');
final RegExp _chapterNumRe = RegExp(
  r'(?:ch(?:apter)?\.?\s*|^)(\d{1,4})\b',
  caseSensitive: false,
);

String _normalizeChapterText(
  String raw, {
  String bookTitle = '',
  String rawAlbum = '',
}) {
  final cleaned = cleanChapterTitle(
    raw,
    bookTitle: bookTitle,
    rawAlbum: rawAlbum,
  );
  return cleaned
      .toLowerCase()
      .replaceAll(_normSeparatorRe, ' ')
      .trim();
}

int? _extractChapterNumber(String raw) {
  final match = _chapterNumRe.firstMatch(raw.trim());
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

/// Resolves which local chapter in [chapters] corresponds to [remoteChapterIndex]
/// and [remoteChapterTitle] across differing formats (e.g., single-file `.m4b`
/// vs multi-file `.mp3`).
///
/// Falls back to the same chapter index when no title or number matches; use
/// [matchChapterIndexByContent] to tell the two apart.
int matchChapterIndex(
  List<Chapter> chapters, {
  int? remoteChapterIndex,
  String? remoteChapterTitle,
  String bookTitle = '',
  String rawAlbum = '',
}) {
  if (chapters.isEmpty) return 0;
  final fallbackIdx = (remoteChapterIndex ?? 0).clamp(0, chapters.length - 1);
  return matchChapterIndexByContent(
        chapters,
        remoteChapterIndex: remoteChapterIndex,
        remoteChapterTitle: remoteChapterTitle,
        bookTitle: bookTitle,
        rawAlbum: rawAlbum,
      ) ??
      fallbackIdx;
}

/// Like [matchChapterIndex], but returns null when the chapter could only be
/// guessed by index (no title text or chapter number matched).
int? matchChapterIndexByContent(
  List<Chapter> chapters, {
  int? remoteChapterIndex,
  String? remoteChapterTitle,
  String bookTitle = '',
  String rawAlbum = '',
}) {
  if (chapters.isEmpty) return null;
  final fallbackIdx = (remoteChapterIndex ?? 0).clamp(0, chapters.length - 1);
  final rawRemote = remoteChapterTitle?.trim() ?? '';
  if (rawRemote.isEmpty) return null;

  final remoteNorm = _normalizeChapterText(
    rawRemote,
    bookTitle: bookTitle,
    rawAlbum: rawAlbum,
  );
  final remoteStripped = remoteNorm.replaceFirst(_leadingDigitsRe, '').trim();

  var bestIdx = -1;
  var bestScore = -1;
  for (var i = 0; i < chapters.length; i++) {
    final localNorm = _normalizeChapterText(
      chapters[i].title,
      bookTitle: bookTitle,
      rawAlbum: rawAlbum,
    );
    final localStripped = localNorm.replaceFirst(_leadingDigitsRe, '').trim();

    var score = -1;
    if (remoteNorm.isNotEmpty && localNorm == remoteNorm) {
      score = 100;
    } else if (remoteStripped.isNotEmpty && localStripped == remoteStripped) {
      score = 90;
    } else if (remoteStripped.length >= 4 &&
        localStripped.length >= 4 &&
        (localStripped.contains(remoteStripped) ||
            remoteStripped.contains(localStripped))) {
      score = 70;
    }

    if (score < 0) continue;
    if (score > bestScore ||
        (score == bestScore &&
            (i - fallbackIdx).abs() < (bestIdx - fallbackIdx).abs())) {
      bestScore = score;
      bestIdx = i;
    }
  }
  if (bestIdx >= 0) return bestIdx;

  final remoteNum = _extractChapterNumber(rawRemote);
  if (remoteNum != null) {
    for (var i = 0; i < chapters.length; i++) {
      final localNum = _extractChapterNumber(chapters[i].title);
      if (localNum == remoteNum) return i;
    }
  }

  return null;
}

/// Projects the remote room state into a local global position.
///
/// 1. If the remote chapter can be matched by title or number, syncs to the
///    exact second within that chapter (robust to differing intros/credits).
/// 2. If it can't, and the editions are structured differently (different
///    chapter counts), maps by the same *fraction* of the book: guessing the
///    same chapter index would land in an unrelated part of a book split into,
///    say, 40 chapters vs 300 files.
/// 3. Otherwise (same structure, or single-chapter files) uses the chapter
///    index or global book time.
int resolveRemoteLocalGlobalMs(
  BookTimeline timeline,
  RoomPlaybackState state, {
  required String bookTitle,
  required String rawAlbum,
  required int nowEpochMs,
  required int clockOffsetMs,
}) {
  final total = timeline.totalDurationMs;
  if (timeline.chapters.length > 1 && state.positionInChapterMs != null) {
    final elapsedMs = (state.playing && state.serverTimeMs > 0)
        ? (nowEpochMs + clockOffsetMs - state.serverTimeMs)
            .clamp(0, 6 * 3600 * 1000)
        : 0;
    final contentIdx = matchChapterIndexByContent(
      timeline.chapters,
      remoteChapterIndex: state.chapterIndex,
      remoteChapterTitle: state.chapterTitle,
      bookTitle: bookTitle,
      rawAlbum: rawAlbum,
    );
    final remoteChapterCount = state.chapterCount;
    final sameStructure = remoteChapterCount == null ||
        remoteChapterCount == timeline.chapters.length;
    if (contentIdx == null &&
        !sameStructure &&
        state.totalDurationMs > 0 &&
        total > 0) {
      final remoteGlobal = projectRoomPositionMs(
        state,
        nowEpochMs: nowEpochMs,
        clockOffsetMs: clockOffsetMs,
      );
      final fraction = (remoteGlobal / state.totalDurationMs).clamp(0.0, 1.0);
      return (fraction * total).round().clamp(0, total);
    }
    final matchedIdx = contentIdx ??
        (state.chapterIndex ?? 0).clamp(0, timeline.chapters.length - 1);
    final projectedInChapter = math.max(
      0,
      state.positionInChapterMs! +
          (state.playing ? (elapsedMs * state.speed).round() : 0),
    );
    final rawLocalGlobal = timeline.toGlobalMs(matchedIdx, projectedInChapter);
    return total > 0 ? rawLocalGlobal.clamp(0, total) : math.max(0, rawLocalGlobal);
  }

  final fallback = projectRoomPositionMs(
    state,
    nowEpochMs: nowEpochMs,
    clockOffsetMs: clockOffsetMs,
  );
  return total > 0 ? fallback.clamp(0, total) : fallback;
}

bool shouldSeekForRemoteSync({
  required int expectedLocalMs,
  required int currentLocalMs,
  required bool isHeartbeat,
}) {
  final driftMs = (expectedLocalMs - currentLocalMs).abs();
  return isHeartbeat ? driftMs > 1500 : driftMs > 450;
}

class BookMatchCandidate {
  const BookMatchCandidate({
    required this.book,
    required this.score,
    required this.durationDiffMs,
    required this.isHighConfidence,
  });

  final BookWithDetails book;
  final double score;
  final int durationDiffMs;
  final bool isHighConfidence;

  String get editionDifferenceLabel {
    final absSec = (durationDiffMs.abs() / 1000).round();
    if (absSec <= 3) return 'Exact duration match';
    final sign = durationDiffMs >= 0 ? '+' : '-';
    if (absSec < 60) return '$sign${absSec}s duration diff';
    final mins = (absSec / 60).round();
    return '$sign${mins}m duration diff';
  }
}

final RegExp _normSeparatorRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

String _normalizeTitle(String raw) =>
    raw.toLowerCase().replaceAll(_normSeparatorRe, ' ').trim();

Set<String> _titleTokens(String raw) => _normalizeTitle(raw)
    .split(' ')
    .where((t) => t.isNotEmpty)
    .toSet();

/// Ranks local books for matching a remote room's [remoteTitle] and
/// [remoteDurationMs], accounting for slightly different editions or lengths.
List<BookMatchCandidate> matchLocalBooks(
  List<BookWithDetails> books, {
  required String remoteTitle,
  required int remoteDurationMs,
}) {
  final targetNorm = _normalizeTitle(remoteTitle);
  final targetTokens = _titleTokens(remoteTitle);

  final results = <BookMatchCandidate>[];
  for (final details in books) {
    if (details.chapters.isEmpty) continue;
    final titleNorm = _normalizeTitle(details.book.displayTitle);
    final rawNorm = _normalizeTitle(details.book.rawAlbum);
    final tokens = {
      ..._titleTokens(details.book.displayTitle),
      ..._titleTokens(details.book.rawAlbum),
    };

    var titleScore = 0.0;
    final exactTitle = titleNorm == targetNorm || rawNorm == targetNorm;
    if (exactTitle && targetNorm.isNotEmpty) {
      titleScore = 100.0;
    } else if (targetNorm.isNotEmpty &&
        (titleNorm.contains(targetNorm) || targetNorm.contains(titleNorm))) {
      titleScore = 75.0;
    } else if (targetTokens.isNotEmpty && tokens.isNotEmpty) {
      final overlap = targetTokens.intersection(tokens).length;
      final union = targetTokens.union(tokens).length;
      titleScore = union == 0 ? 0.0 : (overlap / union) * 70.0;
    }

    final localDur = details.effectiveTotalDurationMs;
    final diffMs = localDur - remoteDurationMs;
    final absDiff = diffMs.abs();
    var durScore = 0.0;
    if (remoteDurationMs > 0 && localDur > 0) {
      if (absDiff <= 5000) {
        durScore = 50.0;
      } else if (absDiff <= 120000) {
        durScore = 30.0;
      } else if ((absDiff / remoteDurationMs) <= 0.08) {
        durScore = 15.0;
      }
    }

    final totalScore = titleScore + durScore;
    final isHighConfidence =
        (exactTitle && absDiff <= 180000) || (titleScore >= 75 && absDiff <= 5000);
    results.add(
      BookMatchCandidate(
        book: details,
        score: totalScore,
        durationDiffMs: diffMs,
        isHighConfidence: isHighConfidence,
      ),
    );
  }

  results.sort((a, b) {
    final scoreCmp = b.score.compareTo(a.score);
    if (scoreCmp != 0) return scoreCmp;
    final diffCmp = a.durationDiffMs.abs().compareTo(b.durationDiffMs.abs());
    if (diffCmp != 0) return diffCmp;
    return naturalCompare(
      a.book.book.displayTitle,
      b.book.book.displayTitle,
    );
  });
  return results;
}

/// Whether [matchedBookId] is the only local book that closely matches the
/// room's, so there is no need to ask which copy to play.
bool isClearBookMatch(
  List<BookWithDetails> books,
  String? matchedBookId,
  RoomPlaybackState room,
) {
  final close = matchLocalBooks(
    books,
    remoteTitle: room.bookTitle,
    remoteDurationMs: room.totalDurationMs,
  ).where((c) => c.isHighConfidence).toList();
  return close.length == 1 && close.single.book.book.id == matchedBookId;
}
