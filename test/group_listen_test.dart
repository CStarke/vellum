import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/group_listen/sync_protocol.dart';
import 'package:vellum/features/player/book_timeline.dart';

import '../tool/relay.dart';

BookWithDetails _makeBook({
  required String id,
  required String title,
  required int durationMs,
}) {
  return BookWithDetails(
    book: Book(
      id: id,
      rootId: 'r1',
      rawAlbum: title,
      displayTitle: title,
      folderPath: '/books/$id',
      totalDurationMs: durationMs,
      formatKind: AudiobookFormat.m4b,
      contentHash: 'hash-$id',
      addedAtMs: 1,
    ),
    chapters: [
      Chapter(
        id: '$id-ch1',
        bookId: id,
        indexNum: 0,
        title: 'Chapter 1',
        filePath: '/books/$id/book.m4b',
        startOffsetMs: 0,
        durationMs: durationMs,
      ),
    ],
  );
}

void main() {
  group('Group Listen protocol & matching', () {
    test('buildRelayWebSocketUri normalizes schemes and hosts', () {
      expect(
        buildRelayWebSocketUri('vellum.workers.dev', 'ab12cd').toString(),
        'wss://vellum.workers.dev/ws?room=AB12CD',
      );
      expect(
        buildRelayWebSocketUri('https://vellum.workers.dev/', 'ab12cd').toString(),
        'wss://vellum.workers.dev/ws?room=AB12CD',
      );
      expect(
        buildRelayWebSocketUri('http://192.168.1.10:8787', 'ab12cd').toString(),
        'ws://192.168.1.10:8787/ws?room=AB12CD',
      );
      expect(buildRelayWebSocketUri('', 'ab12cd'), isNull);
    });

    test('buildInviteLink and parseRoomInvite round-trip codes and URLs', () {
      final httpInvite = buildInviteLink(
        roomCode: 'H7K2M9',
        relayUrl: 'https://relay.example.workers.dev',
      );
      expect(httpInvite, 'https://relay.example.workers.dev/r/H7K2M9');

      final parsedHttp = parseRoomInvite(httpInvite);
      expect(parsedHttp?.roomCode, 'H7K2M9');
      expect(parsedHttp?.relayUrl, 'wss://relay.example.workers.dev');

      final parsedDeep = parseRoomInvite(
        'vellum://listen?room=h7k2m9&relay=wss%3A%2F%2Frelay.example.workers.dev',
      );
      expect(parsedDeep?.roomCode, 'H7K2M9');
      expect(parsedDeep?.relayUrl, 'wss://relay.example.workers.dev');

      final parsedCodeOnly = parseRoomInvite(' h7k2m9 ');
      expect(parsedCodeOnly?.roomCode, 'H7K2M9');
      expect(parsedCodeOnly?.relayUrl, isNull);

      expect(parseRoomInvite('12'), isNull);
    });

    test('projectRoomPositionMs extrapolates while playing and stops when paused', () {
      const playingState = RoomPlaybackState(
        seq: 3,
        bookTitle: 'Dune',
        totalDurationMs: 1000000,
        playing: true,
        globalPositionMs: 60000,
        speed: 1.5,
        serverTimeMs: 10000,
      );
      expect(
        projectRoomPositionMs(
          playingState,
          nowEpochMs: 14000,
          clockOffsetMs: 0,
        ),
        66000,
      );

      const pausedState = RoomPlaybackState(
        seq: 4,
        bookTitle: 'Dune',
        totalDurationMs: 1000000,
        playing: false,
        globalPositionMs: 66000,
        speed: 1.5,
        serverTimeMs: 10000,
      );
      expect(
        projectRoomPositionMs(
          pausedState,
          nowEpochMs: 25000,
          clockOffsetMs: 0,
        ),
        66000,
      );
    });

    test('shouldSeekForRemoteSync uses wider tolerance for heartbeats', () {
      expect(
        shouldSeekForRemoteSync(
          expectedLocalMs: 10000,
          currentLocalMs: 11200,
          isHeartbeat: true,
        ),
        isFalse,
      );
      expect(
        shouldSeekForRemoteSync(
          expectedLocalMs: 10000,
          currentLocalMs: 11600,
          isHeartbeat: true,
        ),
        isTrue,
      );
      expect(
        shouldSeekForRemoteSync(
          expectedLocalMs: 10000,
          currentLocalMs: 10600,
          isHeartbeat: false,
        ),
        isTrue,
      );
    });

    test('matchLocalBooks ranks editions accurately and labels diff', () {
      final books = [
        _makeBook(id: 'other', title: 'Foundation', durationMs: 3600000),
        _makeBook(
          id: 'edition-diff',
          title: 'Project Hail Mary',
          durationMs: 3600000 + 25000,
        ),
        _makeBook(
          id: 'exact',
          title: 'Project Hail Mary',
          durationMs: 3600000,
        ),
      ];

      final ranked = matchLocalBooks(
        books,
        remoteTitle: 'Project Hail Mary',
        remoteDurationMs: 3600000,
      );
      expect(ranked.first.book.book.id, 'exact');
      expect(ranked.first.isHighConfidence, isTrue);
      expect(ranked.first.editionDifferenceLabel, 'Exact duration match');

      expect(ranked[1].book.book.id, 'edition-diff');
      expect(ranked[1].isHighConfidence, isTrue);
      expect(ranked[1].editionDifferenceLabel, '+25s duration diff');
    });

    test('resolveRemoteLocalGlobalMs syncs exact second within chapter across m4b and mp3 editions', () {
      // Multi-file MP3 edition has an extra Opening Credits track AND 90s longer
      // Ch 1, while Host is in Ch 2 ("Occlumency") of an M4B at 0:42 (+4s @ 1.5x -> 0:48).
      final mp3Chapters = [
        const Chapter(
          id: 'mp3-0',
          bookId: 'b-mp3',
          indexNum: 0,
          title: '00 - Opening Credits',
          filePath: '/mp3/00.mp3',
          startOffsetMs: 0,
          durationMs: 30000,
        ),
        const Chapter(
          id: 'mp3-1',
          bookId: 'b-mp3',
          indexNum: 1,
          title: '01 - Chapter 1',
          filePath: '/mp3/01.mp3',
          startOffsetMs: 0,
          durationMs: 690000,
        ),
        const Chapter(
          id: 'mp3-2',
          bookId: 'b-mp3',
          indexNum: 2,
          title: '02 - Occlumency',
          filePath: '/mp3/02.mp3',
          startOffsetMs: 0,
          durationMs: 800000,
        ),
      ];
      final timeline = BookTimeline(mp3Chapters);
      const remoteM4bState = RoomPlaybackState(
        seq: 5,
        bookTitle: 'Order of the Phoenix',
        totalDurationMs: 1400000,
        playing: true,
        globalPositionMs: 642000,
        speed: 1.5,
        serverTimeMs: 10000,
        chapterIndex: 1, // Host's 2nd chapter (no Opening Credits)
        chapterTitle: 'Occlumency',
        positionInChapterMs: 42000,
      );

      final localGlobalMs = resolveRemoteLocalGlobalMs(
        timeline,
        remoteM4bState,
        bookTitle: 'Order of the Phoenix',
        rawAlbum: 'Order of the Phoenix',
        nowEpochMs: 14000,
        clockOffsetMs: 0,
      );
      final target = timeline.fromGlobalMs(localGlobalMs);
      expect(target.chapterIndex, 2); // Matched "02 - Occlumency" despite index shift!
      expect(target.positionInChapterMs, 48000); // Exact 42s + 4s*1.5x inside chapter.
    });
  });

  group('LocalGroupListenRelay WebSocket integration', () {
    test('syncs room state, member list, ping/pong, and monotonic seq', () async {
      final relay = LocalGroupListenRelay();
      final port = await relay.start();
      addTearDown(relay.stop);

      final host = await WebSocket.connect('ws://127.0.0.1:$port/ws?room=ABC123');
      addTearDown(host.close);
      final hostEvents = StreamController<Map<String, dynamic>>.broadcast();
      host.listen((raw) {
        hostEvents.add((jsonDecode(raw as String) as Map).cast<String, dynamic>());
      });

      host.add(jsonEncode({
        'type': 'join',
        'clientId': 'host-1',
        'name': 'Alex',
        'state': {
          'bookTitle': 'The Hobbit',
          'totalDurationMs': 3600000,
          'playing': true,
          'globalPositionMs': 120000,
          'speed': 1.25,
          'chapterIndex': 2,
          'chapterTitle': 'An Unexpected Party',
          'positionInChapterMs': 35000,
        },
      }));

      final hostWelcome = await hostEvents.stream.firstWhere(
        (m) => m['type'] == 'welcome',
      );
      expect((hostWelcome['state'] as Map)['seq'], 1);
      expect((hostWelcome['state'] as Map)['bookTitle'], 'The Hobbit');
      expect((hostWelcome['state'] as Map)['chapterIndex'], 2);
      expect((hostWelcome['state'] as Map)['positionInChapterMs'], 35000);

      final friend = await WebSocket.connect('ws://127.0.0.1:$port/ws?room=ABC123');
      addTearDown(friend.close);
      final friendEvents = StreamController<Map<String, dynamic>>.broadcast();
      friend.listen((raw) {
        friendEvents.add((jsonDecode(raw as String) as Map).cast<String, dynamic>());
      });

      friend.add(jsonEncode({
        'type': 'join',
        'clientId': 'friend-1',
        'name': 'Maya',
      }));

      final friendWelcome = await friendEvents.stream.firstWhere(
        (m) => m['type'] == 'welcome',
      );
      final members = friendWelcome['members'] as List;
      expect(members.length, 2);
      expect((friendWelcome['state'] as Map)['globalPositionMs'], 120000);

      // Collaborative update from friend increments seq and notifies host.
      final hostStateFuture = hostEvents.stream.firstWhere(
        (m) => m['type'] == 'room_state',
      );
      friend.add(jsonEncode({
        'type': 'update_state',
        'actionLabel': 'paused',
        'state': {
          'bookTitle': 'The Hobbit',
          'totalDurationMs': 3600000,
          'playing': false,
          'globalPositionMs': 145000,
          'speed': 1.25,
          'chapterTitle': 'An Unexpected Party',
        },
      }));

      final synced = await hostStateFuture;
      final stateMap = (synced['state'] as Map).cast<String, dynamic>();
      expect(stateMap['seq'], 2);
      expect(stateMap['playing'], isFalse);
      expect(stateMap['globalPositionMs'], 145000);
      expect(stateMap['updatedByName'], 'Maya');
      expect(stateMap['actionLabel'], 'paused');

      // Ping / pong for clock skew estimation.
      final pongFuture = friendEvents.stream.firstWhere(
        (m) => m['type'] == 'pong',
      );
      friend.add(jsonEncode({'type': 'ping', 'clientTimeMs': 123456}));
      final pong = await pongFuture;
      expect(pong['clientTimeMs'], 123456);
      expect(pong['serverTimeMs'], isA<int>());
    });
  });
}
