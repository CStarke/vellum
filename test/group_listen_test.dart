import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/models/audiobook.dart';
import 'package:vellum/features/group_listen/group_listen_controller.dart';
import 'package:vellum/features/group_listen/party_keepalive_bridge.dart';
import 'package:vellum/features/group_listen/sync_protocol.dart';
import 'package:vellum/features/player/book_timeline.dart';
import 'package:vellum/features/player/vellum_audio_handler.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../tool/relay.dart';

class _StubAudioHandler extends Fake implements VellumAudioHandler {
  final List<bool> listeningPartyStates = [];
  final List<bool> pausedIdleSleepCalls = [];

  @override
  bool get isHeldByInterruption => false;

  @override
  ActivePlaybackSnapshot get currentSnapshot => const ActivePlaybackSnapshot();

  @override
  Stream<LocalPlaybackControlEvent> get localControlEvents =>
      const Stream<LocalPlaybackControlEvent>.empty();

  @override
  Future<void> setListeningPartyActive(bool active) async {
    listeningPartyStates.add(active);
  }

  @override
  Future<void> setPartyPausedIdleSleep(bool sleep) async {
    pausedIdleSleepCalls.add(sleep);
  }

  Future<void> Function()? beforeTaskRemoved;

  @override
  void setBeforeTaskRemoved(Future<void> Function()? callback) {
    beforeTaskRemoved = callback;
  }

  Future<void> closeStreams() async {}
}

class _RecordingKeepaliveBridge implements PartyKeepaliveBridge {
  final List<({bool active})> syncCalls = [];
  VoidCallback? onNetworkChanged;
  bool disposed = false;

  @override
  void setCallbacks({VoidCallback? onNetworkChanged}) {
    this.onNetworkChanged = onNetworkChanged;
  }

  @override
  Future<void> syncState({required bool active}) async {
    syncCalls.add((active: active));
  }

  @override
  void dispose() {
    disposed = true;
  }
}

class _StubSink extends Fake implements WebSocketSink {
  _StubSink(this.onClose, [this.onAdd]);

  final Future<void> Function() onClose;
  final void Function(dynamic data)? onAdd;

  @override
  void add(dynamic data) => onAdd?.call(data);

  @override
  Future<void> close([int? closeCode, String? closeReason]) => onClose();
}

class _StubChannel extends Fake implements WebSocketChannel {
  _StubChannel({
    required this.readyFuture,
    Future<void> Function()? onClose,
    void Function(dynamic data)? onAdd,
  }) : _sink = _StubSink(onClose ?? () async {}, onAdd);

  final Future<void> readyFuture;
  final _StubSink _sink;
  final StreamController<dynamic> _incoming = StreamController<dynamic>.broadcast();

  void emitServerJson(Map<String, dynamic> payload) {
    _incoming.add(jsonEncode(payload));
  }

  Future<void> closeIncoming() => _incoming.close();

  @override
  Future<void> get ready => readyFuture;

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _sink;
}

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

    test('unmatched chapters across different editions map by book fraction', () {
      // Local: 4 numbered files of 25 min. Remote: 40 chapters with titles that
      // share nothing with ours (no text or number match possible).
      final chapters = [
        for (var i = 0; i < 4; i++)
          Chapter(
            id: 'f$i',
            bookId: 'b',
            indexNum: i,
            title: 'Part ${'ABCD'[i]}',
            filePath: '/b/$i.mp3',
            startOffsetMs: 0,
            durationMs: 1500000,
          ),
      ];
      final timeline = BookTimeline(chapters); // 100 min total
      const remote = RoomPlaybackState(
        seq: 3,
        bookTitle: 'Dune',
        totalDurationMs: 6000000, // also 100 min
        playing: false,
        globalPositionMs: 4500000, // 75% through
        speed: 1.0,
        serverTimeMs: 1,
        chapterIndex: 2, // index 2 locally would be minute 50-75: wrong
        chapterTitle: 'The Spice Must Flow',
        positionInChapterMs: 10000,
        chapterCount: 40,
      );
      final local = resolveRemoteLocalGlobalMs(
        timeline,
        remote,
        bookTitle: 'Dune',
        rawAlbum: 'Dune',
        nowEpochMs: 1,
        clockOffsetMs: 0,
      );
      expect(local, 4500000);

      // Same structure (or an older client that omits chapterCount) keeps the
      // chapter-index behaviour.
      const legacy = RoomPlaybackState(
        seq: 3,
        bookTitle: 'Dune',
        totalDurationMs: 6000000,
        playing: false,
        globalPositionMs: 4500000,
        speed: 1.0,
        serverTimeMs: 1,
        chapterIndex: 2,
        chapterTitle: 'The Spice Must Flow',
        positionInChapterMs: 10000,
      );
      expect(
        resolveRemoteLocalGlobalMs(
          timeline,
          legacy,
          bookTitle: 'Dune',
          rawAlbum: 'Dune',
          nowEpochMs: 1,
          clockOffsetMs: 0,
        ),
        3000000 + 10000,
      );
    });

    test('room state parses numbers sent as doubles by the JS relay', () {
      final state = RoomPlaybackState.fromMap({
        'seq': 4.0,
        'bookTitle': 'Dune',
        'totalDurationMs': 6000000.0,
        'playing': true,
        'globalPositionMs': 1500.0,
        'speed': 1,
        'serverTimeMs': 99.0,
        'chapterCount': 12.0,
      });
      expect(state.seq, 4);
      expect(state.globalPositionMs, 1500);
      expect(state.chapterCount, 12);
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

  group('GroupListenController resilience', () {
    test('leaveRoom exits immediately even if handshake hangs or throws late', () async {
      final readyCompleter = Completer<void>();
      final closeHang = Completer<void>();
      final controller = GroupListenController(
        audioHandler: _StubAudioHandler(),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) => _StubChannel(
          readyFuture: readyCompleter.future,
          onClose: () => closeHang.future,
        ),
      );
      addTearDown(() async {
        if (!closeHang.isCompleted) closeHang.complete();
        controller.dispose();
      });

      final joined = await controller.joinRoom(
        inviteInput: 'https://vellum-sync-relay.cjstar.workers.dev/r/ABC123',
      );
      expect(joined, isTrue);
      expect(controller.state.isInRoom, isTrue);

      // Tapping Leave while socket/DNS is stuck must reset immediately without
      // waiting on closeHang or readyCompleter.
      await controller.leaveRoom();
      expect(controller.state.isInRoom, isFalse);
      expect(controller.state.status, GroupListenStatus.idle);
      expect(controller.state.errorMessage, isNull);

      // Even when the stale socket fails afterwards, state stays cleanly idle.
      readyCompleter.completeError(
        const SocketException(
          "Failed host lookup: 'vellum-sync-relay.cjstar.workers.dev'",
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.isInRoom, isFalse);
      expect(controller.state.errorMessage, isNull);
    });

    test('room codes use the built-in relay; links keep their own', () async {
      final uris = <Uri>[];
      final controller = GroupListenController(
        audioHandler: _StubAudioHandler(),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (uri) {
          uris.add(uri);
          return _StubChannel(readyFuture: Future.value());
        },
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(inviteInput: 'abc123');
      expect(
        controller.state.shareLink,
        'https://vellum-sync-relay.cjstar.workers.dev/r/ABC123',
      );
      await controller.joinRoom(inviteInput: 'https://other.example.com/r/XYZ789');
      expect([for (final u in uris) u.toString()], [
        'wss://vellum-sync-relay.cjstar.workers.dev/ws?room=ABC123',
        'wss://other.example.com/ws?room=XYZ789',
      ]);
      await controller.leaveRoom();
    });

    test('formats DNS lookup failures concisely', () async {
      final handler = _StubAudioHandler();
      final controller = GroupListenController(
        relayUrl: 'https://custom-relay.example.com',
        audioHandler: handler,
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) => _StubChannel(
          readyFuture: Future<void>.error(
            WebSocketChannelException.from(
              const SocketException(
                "Failed host lookup: 'vellum-sync-relay.cjstar.workers.dev'",
              ),
            ),
          ),
        ),
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'ABC123',
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.state.errorMessage,
        "Can't reach the Listening Party server. Check your internet connection, or switch off restricted public Wi-Fi.",
      );
      await controller.leaveRoom();
      expect(handler.listeningPartyStates, [true, false]);
    });

    test('keepalive is held for the whole party and released on leave', () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      final bridge = _RecordingKeepaliveBridge();
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: bridge,
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) => _StubChannel(readyFuture: Future.value()),
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'ROOM42',
      );
      await Future<void>.delayed(Duration.zero);
      expect(bridge.syncCalls.last.active, isTrue);
      expect(bridge.onNetworkChanged, isNotNull);

      await controller.leaveRoom();
      expect(controller.state.isInRoom, isFalse);
      expect(bridge.syncCalls.last.active, isFalse);
    });

    test('pong watchdog reconnects silent sockets and network change recovers', () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      final bridge = _RecordingKeepaliveBridge();
      var fakeNow = 1000;
      var connectCount = 0;
      final channels = <_StubChannel>[];
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: bridge,
        nowEpochMs: () => fakeNow,
        heartbeatInterval: const Duration(milliseconds: 25),
        pongTimeout: const Duration(milliseconds: 60),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) {
          connectCount++;
          final ch = _StubChannel(readyFuture: Future.value());
          channels.add(ch);
          return ch;
        },
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'WDOG12',
      );
      await Future<void>.delayed(Duration.zero);
      expect(connectCount, 1);

      channels.first.emitServerJson({
        'type': 'welcome',
        'clientId': controller.state.clientId,
        'memberCount': 1,
        'members': [
          {'clientId': controller.state.clientId, 'name': 'Listener', 'online': true},
        ],
        'state': null,
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, GroupListenStatus.connected);

      // Advance fake clock past pongTimeout without any server message -> reconnects.
      fakeNow += 100;
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(controller.state.status, GroupListenStatus.reconnecting);
      expect(controller.state.errorMessage, isNull);

      // Trigger network change callback -> connects immediately.
      await controller.onNetworkChanged();
      await Future<void>.delayed(Duration.zero);
      expect(connectCount, greaterThanOrEqualTo(2));
      channels.last.emitServerJson({
        'type': 'welcome',
        'clientId': controller.state.clientId,
        'memberCount': 1,
        'members': [
          {'clientId': controller.state.clientId, 'name': 'Listener', 'online': true},
        ],
        'state': null,
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, GroupListenStatus.connected);
    });

    test('welcome resets tracked seq on room recreation and idle sleep pauses locks', () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      final bridge = _RecordingKeepaliveBridge();
      var fakeNow = 10000;
      final channels = <_StubChannel>[];
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: bridge,
        nowEpochMs: () => fakeNow,
        heartbeatInterval: const Duration(milliseconds: 25),
        pongTimeout: const Duration(seconds: 60),
        pausedIdleSleepTimeout: const Duration(milliseconds: 500),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) {
          final ch = _StubChannel(readyFuture: Future.value());
          channels.add(ch);
          return ch;
        },
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'REBASE',
      );
      await Future<void>.delayed(Duration.zero);
      channels.first.emitServerJson({
        'type': 'welcome',
        'clientId': 'c1',
        'members': const [],
        'state': {
          'seq': 15,
          'bookTitle': 'Dune',
          'totalDurationMs': 600000,
          'playing': false,
          'globalPositionMs': 5000,
          'speed': 1.0,
          'serverTimeMs': fakeNow,
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.roomState?.seq, 15);

      // Simulate the socket dropping, then reconnecting to a recreated room
      // whose seq restarted at 1 -> 2.
      await channels.first.closeIncoming();
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, GroupListenStatus.reconnecting);
      await controller.onNetworkChanged();
      await Future<void>.delayed(Duration.zero);
      channels.last.emitServerJson({
        'type': 'welcome',
        'clientId': 'c1',
        'members': const [],
        'state': {
          'seq': 1,
          'bookTitle': 'Dune',
          'totalDurationMs': 600000,
          'playing': false,
          'globalPositionMs': 9000,
          'speed': 1.0,
          'serverTimeMs': fakeNow,
        },
      });
      await Future<void>.delayed(Duration.zero);
      channels.last.emitServerJson({
        'type': 'room_state',
        'isHeartbeat': false,
        'state': {
          'seq': 2,
          'bookTitle': 'Dune',
          'totalDurationMs': 600000,
          'playing': false,
          'globalPositionMs': 12000,
          'speed': 1.0,
          'serverTimeMs': fakeNow,
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.roomState?.seq, 2);
      expect(controller.state.roomState?.globalPositionMs, 12000);

      // Advance paused idle clock past pausedIdleSleepTimeout -> releases locks.
      fakeNow += 600;
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(controller.isPausedIdleSleeping, isTrue);
      expect(handler.pausedIdleSleepCalls, contains(true));
      expect(bridge.syncCalls.last.active, isFalse);

      // Resuming app wakes back up.
      await controller.onAppResumed();
      expect(controller.isPausedIdleSleeping, isFalse);
      expect(handler.pausedIdleSleepCalls.last, isFalse);
    });

    test('resolveAudioInterruptionAction ducks in party and pauses solo', () {
      final duckBegin = AudioInterruptionEvent(true, AudioInterruptionType.duck);
      final duckEnd = AudioInterruptionEvent(false, AudioInterruptionType.duck);
      final callBegin = AudioInterruptionEvent(true, AudioInterruptionType.pause);
      final callEnd = AudioInterruptionEvent(false, AudioInterruptionType.pause);

      // In Listening Party: notification chime ducks instead of pausing.
      expect(
        resolveAudioInterruptionAction(
          duckBegin,
          inListeningParty: true,
          isPlaying: true,
          isDucked: false,
          pausedByInterruption: false,
        ),
        InterruptionAction.duck,
      );
      expect(
        resolveAudioInterruptionAction(
          duckEnd,
          inListeningParty: true,
          isPlaying: true,
          isDucked: true,
          pausedByInterruption: false,
        ),
        InterruptionAction.unduck,
      );

      // Solo: notification chime pauses and resumes after finishing.
      expect(
        resolveAudioInterruptionAction(
          duckBegin,
          inListeningParty: false,
          isPlaying: true,
          isDucked: false,
          pausedByInterruption: false,
        ),
        InterruptionAction.pauseLocal,
      );
      expect(
        resolveAudioInterruptionAction(
          duckEnd,
          inListeningParty: false,
          isPlaying: false,
          isDucked: false,
          pausedByInterruption: true,
        ),
        InterruptionAction.resumeLocal,
      );

      // Real call / transient focus loss pauses locally then resumes.
      expect(
        resolveAudioInterruptionAction(
          callBegin,
          inListeningParty: true,
          isPlaying: true,
          isDucked: false,
          pausedByInterruption: false,
        ),
        InterruptionAction.pauseLocal,
      );
      expect(
        resolveAudioInterruptionAction(
          callEnd,
          inListeningParty: true,
          isPlaying: false,
          isDucked: false,
          pausedByInterruption: true,
        ),
        InterruptionAction.resumeLocal,
      );
    });

    test('interruption hold ignores heartbeats mid-call and catches up on unpause', () async {
      final relay = LocalGroupListenRelay();
      final port = await relay.start();
      addTearDown(relay.stop);

      final book = _makeBook(
        id: 'b-party',
        title: 'The Hobbit',
        durationMs: 3600000,
      );
      final controlController =
          StreamController<LocalPlaybackControlEvent>.broadcast();
      addTearDown(controlController.close);

      var held = false;
      var localSnapshot = ActivePlaybackSnapshot(
        book: book,
        timeline: BookTimeline(book.chapters),
        currentChapterIndex: 0,
        positionInChapterMs: 10000,
        globalPositionMs: 10000,
        isPlaying: false,
      );
      final remoteSyncCalls = <({bool playing, int? globalPositionMs})>[];
      final syncedCompleter = Completer<void>();

      final handler = _FakePartyAudioHandler(
        readSnapshot: () => localSnapshot,
        readHeld: () => held,
        controlEvents: controlController.stream,
        onApplyRemote: ({
          required bool playing,
          int? globalPositionMs,
          double? speed,
        }) async {
          remoteSyncCalls.add((
            playing: playing,
            globalPositionMs: globalPositionMs,
          ));
          localSnapshot = ActivePlaybackSnapshot(
            book: book,
            timeline: BookTimeline(book.chapters),
            currentChapterIndex: 0,
            positionInChapterMs: globalPositionMs ?? localSnapshot.globalPositionMs,
            globalPositionMs: globalPositionMs ?? localSnapshot.globalPositionMs,
            isPlaying: playing,
          );
          if (!syncedCompleter.isCompleted) syncedCompleter.complete();
        },
      );

      // Host advances room to 90s while this listener is paused for a call.
      final host = await WebSocket.connect('ws://127.0.0.1:$port/ws?room=XYZ789');
      addTearDown(host.close);
      final hostEvents = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(hostEvents.close);
      final hostMessages = <Map<String, dynamic>>[];
      host.listen((raw) {
        final decoded = (jsonDecode(raw as String) as Map).cast<String, dynamic>();
        hostMessages.add(decoded);
        // Teardowns run in reverse order, so hostEvents can close before the
        // socket stops delivering late presence messages.
        if (!hostEvents.isClosed) hostEvents.add(decoded);
      });
      host.add(jsonEncode({
        'type': 'join',
        'clientId': 'host-1',
        'name': 'Maya',
        'state': {
          'bookTitle': 'The Hobbit',
          'totalDurationMs': 3600000,
          'playing': true,
          'globalPositionMs': 90000,
          'speed': 1.0,
          'chapterIndex': 0,
          'chapterTitle': 'Chapter 1',
          'positionInChapterMs': 90000,
        },
      }));
      await hostEvents.stream.firstWhere((m) => m['type'] == 'welcome');

      // Listener joins while held (e.g., mid-call or headphones unplugged).
      held = true;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final controller = GroupListenController(
        relayUrl: 'ws://127.0.0.1:$port',
        audioHandler: handler,
        loadLibraryBooks: () async => [book],
        readSettings: () => const AppSettings(listenerName: 'Alex'),
        nowEpochMs: () => nowMs,
      );
      addTearDown(controller.dispose);

      final matchedFuture = controller.stateStream.firstWhere(
        (s) => s.status == GroupListenStatus.connected && s.matchedBookId == book.book.id,
      );
      await controller.joinRoom(
        inviteInput: 'XYZ789',
      );
      await matchedFuture;

      // Held listener must NOT start playing while interrupted.
      expect(remoteSyncCalls, isEmpty);
      expect(controller.state.roomState?.globalPositionMs, 90000);

      // Listener finishes call / plugs headphones back in and unpauses at 10s.
      held = false;
      localSnapshot = ActivePlaybackSnapshot(
        book: book,
        timeline: BookTimeline(book.chapters),
        currentChapterIndex: 0,
        positionInChapterMs: 10000,
        globalPositionMs: 10000,
        isPlaying: true,
      );
      controlController.add(
        const LocalPlaybackControlEvent(
          kind: LocalControlKind.play,
          globalPositionMs: 10000,
          isPlaying: true,
          playbackSpeed: 1.0,
          chapterIndex: 0,
          positionInChapterMs: 10000,
          fromInterruptionHold: true,
        ),
      );
      await syncedCompleter.future;
      await Future<void>.delayed(Duration.zero);

      // Listener caught up to ~90s instead of pulling host back to 10s.
      expect(remoteSyncCalls.length, 1);
      expect(remoteSyncCalls.single.playing, isTrue);
      expect(remoteSyncCalls.single.globalPositionMs, greaterThanOrEqualTo(90000));
      expect(
        hostMessages.where((m) => m['type'] == 'room_state'),
        isEmpty,
      );
    });
  });

  group('Stay connected / leave immediately', () {
    test('auto-match loads the library once per room book, not per heartbeat',
        () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      var loads = 0;
      final channels = <_StubChannel>[];
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: _RecordingKeepaliveBridge(),
        loadLibraryBooks: () async {
          loads++;
          return const []; // nothing matches
        },
        readSettings: () => const AppSettings(),
        channelFactory: (_) {
          final ch = _StubChannel(readyFuture: Future.value());
          channels.add(ch);
          return ch;
        },
      );
      addTearDown(controller.dispose);

      Map<String, dynamic> state(int seq, String title) => {
            'seq': seq,
            'bookTitle': title,
            'totalDurationMs': 600000,
            'playing': true,
            'globalPositionMs': seq * 1000,
            'speed': 1.0,
            'serverTimeMs': 1,
          };

      await controller.joinRoom(
        inviteInput: 'MATCH1',
      );
      await Future<void>.delayed(Duration.zero);
      final ch = channels.single;
      ch.emitServerJson({'type': 'welcome', 'members': const [], 'state': state(1, 'Dune')});
      for (var seq = 2; seq <= 6; seq++) {
        ch.emitServerJson({'type': 'room_state', 'isHeartbeat': true, 'state': state(seq, 'Dune')});
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loads, 1);

      // The room switching to another book is worth one more try.
      ch.emitServerJson({'type': 'room_state', 'isHeartbeat': false, 'state': state(7, 'Emma')});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loads, 2);
    });

    Future<(WebSocket, Stream<Map<String, dynamic>>)> connectRaw(
      int port,
      String room,
    ) async {
      final ws = await WebSocket.connect('ws://127.0.0.1:$port/ws?room=$room');
      final events = ws
          .map((raw) => (jsonDecode(raw as String) as Map).cast<String, dynamic>())
          .asBroadcastStream();
      return (ws, events);
    }

    const hobbitState = {
      'bookTitle': 'The Hobbit',
      'totalDurationMs': 3600000,
      'playing': false,
      'globalPositionMs': 1000,
      'speed': 1.0,
      'chapterIndex': 0,
      'chapterTitle': 'Chapter 1',
      'positionInChapterMs': 1000,
    };

    test('relay resends missed state when a ping reports a stale seq', () async {
      final relay = LocalGroupListenRelay();
      final port = await relay.start();
      addTearDown(relay.stop);

      final (host, hostEvents) = await connectRaw(port, 'CATCH1');
      addTearDown(host.close);
      host.add(jsonEncode({
        'type': 'join',
        'clientId': 'host',
        'name': 'Maya',
        'state': hobbitState,
      }));
      await hostEvents.firstWhere((m) => m['type'] == 'welcome');

      final (friend, friendEvents) = await connectRaw(port, 'CATCH1');
      addTearDown(friend.close);
      friend.add(jsonEncode({'type': 'join', 'clientId': 'friend', 'name': 'Alex'}));
      await friendEvents.firstWhere((m) => m['type'] == 'welcome');

      // Host resumes (seq 2). Pretend the friend never received it.
      host.add(jsonEncode({
        'type': 'update_state',
        'actionLabel': 'Maya resumed',
        'state': {...hobbitState, 'playing': true},
      }));
      await hostEvents.firstWhere((m) => m['type'] == 'ack');

      final catchUp = friendEvents.firstWhere(
        (m) => m['type'] == 'room_state' && m['catchUp'] == true,
      );
      friend.add(jsonEncode({'type': 'ping', 'clientTimeMs': 1, 'lastSeq': 1}));
      final resent = await catchUp;
      expect((resent['state'] as Map)['seq'], 2);
      expect((resent['state'] as Map)['playing'], isTrue);
    });

    test('relay rejects joins to rooms nobody started', () async {
      final relay = LocalGroupListenRelay();
      final port = await relay.start();
      addTearDown(relay.stop);

      final (ws, events) = await connectRaw(port, 'TYPO99');
      addTearDown(ws.close);
      ws.add(jsonEncode({'type': 'join', 'clientId': 'c1', 'name': 'Alex'}));
      final reply = await events.first;
      expect(reply['type'], 'room_not_found');
    });

    test('relay evicts the old socket when the same client rejoins', () async {
      final relay = LocalGroupListenRelay();
      final port = await relay.start();
      addTearDown(relay.stop);

      final (host, hostEvents) = await connectRaw(port, 'GHOST1');
      addTearDown(host.close);
      host.add(jsonEncode({
        'type': 'join',
        'clientId': 'host',
        'name': 'Maya',
        'state': hobbitState,
      }));
      await hostEvents.firstWhere((m) => m['type'] == 'welcome');

      final (oldSock, oldEvents) = await connectRaw(port, 'GHOST1');
      oldSock.add(jsonEncode({'type': 'join', 'clientId': 'friend', 'name': 'Alex'}));
      await oldEvents.firstWhere((m) => m['type'] == 'welcome');
      final oldClosed = oldSock.done;

      final (newSock, newEvents) = await connectRaw(port, 'GHOST1');
      addTearDown(newSock.close);
      newSock.add(jsonEncode({'type': 'join', 'clientId': 'friend', 'name': 'Alex'}));
      final welcome = await newEvents.firstWhere((m) => m['type'] == 'welcome');

      await oldClosed.timeout(const Duration(seconds: 2));
      expect(oldSock.closeCode, 4001);
      final ids = [for (final m in welcome['members'] as List) (m as Map)['clientId']];
      expect(ids, ['host', 'friend']);
    });

    test('relay ignores a heartbeat that would un-pause a paused room', () async {
      final relay = LocalGroupListenRelay();
      final port = await relay.start();
      addTearDown(relay.stop);

      final (host, hostEvents) = await connectRaw(port, 'RACE01');
      addTearDown(host.close);
      host.add(jsonEncode({
        'type': 'join',
        'clientId': 'host',
        'name': 'Maya',
        'state': hobbitState, // paused
      }));
      await hostEvents.firstWhere((m) => m['type'] == 'welcome');

      host.add(jsonEncode({
        'type': 'heartbeat',
        'state': {...hobbitState, 'playing': true},
      }));
      final ack = await hostEvents.firstWhere((m) => m['type'] == 'ack');
      expect(ack['seq'], 1, reason: 'state must not advance');
    });

    test('network change keeps a healthy socket instead of reconnecting', () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      var connectCount = 0;
      final channels = <_StubChannel>[];
      final sent = <Map<String, dynamic>>[];
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: _RecordingKeepaliveBridge(),
        resumeVerifyTimeout: const Duration(milliseconds: 40),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) {
          connectCount++;
          late final _StubChannel ch;
          ch = _StubChannel(
            readyFuture: Future.value(),
            onAdd: (data) {
              final msg = (jsonDecode(data as String) as Map).cast<String, dynamic>();
              sent.add(msg);
              // A healthy relay answers pings.
              if (msg['type'] == 'ping') {
                scheduleMicrotask(() => ch.emitServerJson({
                      'type': 'pong',
                      'clientTimeMs': msg['clientTimeMs'],
                      'serverTimeMs': msg['clientTimeMs'],
                    }));
              }
            },
          );
          channels.add(ch);
          return ch;
        },
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'HEALTH',
      );
      await Future<void>.delayed(Duration.zero);
      channels.single.emitServerJson({
        'type': 'welcome',
        'members': const [],
        'state': {
          'seq': 3,
          'bookTitle': 'Dune',
          'totalDurationMs': 600000,
          'playing': false,
          'globalPositionMs': 0,
          'speed': 1.0,
          'serverTimeMs': 1,
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, GroupListenStatus.connected);

      await controller.onNetworkChanged();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(connectCount, 1);
      expect(controller.state.status, GroupListenStatus.connected);
      // The verify ping reports the last applied seq for catch-up.
      expect(
        sent.lastWhere((m) => m['type'] == 'ping')['lastSeq'],
        3,
      );
    });

    test('room_not_found leaves the room with a clear error', () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      final channels = <_StubChannel>[];
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: _RecordingKeepaliveBridge(),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) {
          final ch = _StubChannel(readyFuture: Future.value());
          channels.add(ch);
          return ch;
        },
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'TYPO99',
      );
      await Future<void>.delayed(Duration.zero);
      channels.single.emitServerJson({'type': 'room_not_found'});
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.isInRoom, isFalse);
      expect(controller.state.errorMessage, contains('TYPO99'));
    });

    test('leave is sent even while still connecting, and app close leaves', () async {
      final handler = _StubAudioHandler();
      addTearDown(handler.closeStreams);
      final sent = <String>[];
      final controller = GroupListenController(
        relayUrl: 'https://relay.example.com',
        audioHandler: handler,
        keepaliveBridge: _RecordingKeepaliveBridge(),
        loadLibraryBooks: () async => const [],
        readSettings: () => const AppSettings(),
        channelFactory: (_) => _StubChannel(
          readyFuture: Future.value(),
          onAdd: (data) =>
              sent.add(((jsonDecode(data as String) as Map)['type']) as String),
        ),
      );
      addTearDown(controller.dispose);

      await controller.joinRoom(
        inviteInput: 'CLOSE1',
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, GroupListenStatus.connecting);

      // Swiping the app away runs the registered hook.
      expect(handler.beforeTaskRemoved, isNotNull);
      await handler.beforeTaskRemoved!();
      expect(sent, contains('leave'));
      expect(controller.state.isInRoom, isFalse);
    });
  });
}

class _FakePartyAudioHandler extends Fake implements VellumAudioHandler {
  _FakePartyAudioHandler({
    required this.readSnapshot,
    required this.readHeld,
    required this.controlEvents,
    required this.onApplyRemote,
  });

  final ActivePlaybackSnapshot Function() readSnapshot;
  final bool Function() readHeld;
  final Stream<LocalPlaybackControlEvent> controlEvents;
  final Future<void> Function({
    required bool playing,
    int? globalPositionMs,
    double? speed,
  }) onApplyRemote;

  @override
  ActivePlaybackSnapshot get currentSnapshot => readSnapshot();

  @override
  bool get isHeldByInterruption => readHeld();

  @override
  Stream<LocalPlaybackControlEvent> get localControlEvents => controlEvents;

  @override
  Future<void> setListeningPartyActive(bool active) async {}

  @override
  Future<void> setPartyPausedIdleSleep(bool sleep) async {}

  @override
  void setBeforeTaskRemoved(Future<void> Function()? callback) {}

  @override
  Future<void> applyRemotePlaybackState({
    required bool playing,
    int? globalPositionMs,
    double? speed,
  }) =>
      onApplyRemote(
        playing: playing,
        globalPositionMs: globalPositionMs,
        speed: speed,
      );
}
