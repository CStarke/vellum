import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../player/book_timeline.dart';
import '../player/vellum_audio_handler.dart';
import 'sync_protocol.dart';

typedef WebSocketChannelFactory = WebSocketChannel Function(Uri uri);

enum GroupListenStatus {
  idle,
  connecting,
  connected,
  reconnecting,
}

class GroupListenState {
  const GroupListenState({
    this.status = GroupListenStatus.idle,
    this.roomCode,
    this.relayUrl,
    this.clientId,
    this.members = const [],
    this.roomState,
    this.matchedBookId,
    this.activityMessage,
    this.errorMessage,
  });

  final GroupListenStatus status;
  final String? roomCode;
  final String? relayUrl;
  final String? clientId;
  final List<RoomMember> members;
  final RoomPlaybackState? roomState;
  final String? matchedBookId;
  final String? activityMessage;
  final String? errorMessage;

  bool get isInRoom => status != GroupListenStatus.idle && roomCode != null;
  int get memberCount => math.max(members.length, isInRoom ? 1 : 0);

  String? get shareLink => roomCode == null
      ? null
      : buildInviteLink(roomCode: roomCode!, relayUrl: relayUrl);

  GroupListenState copyWith({
    GroupListenStatus? status,
    String? roomCode,
    String? relayUrl,
    String? clientId,
    List<RoomMember>? members,
    RoomPlaybackState? roomState,
    bool clearRoomState = false,
    String? matchedBookId,
    bool clearMatchedBook = false,
    String? activityMessage,
    bool clearActivity = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return GroupListenState(
      status: status ?? this.status,
      roomCode: roomCode ?? this.roomCode,
      relayUrl: relayUrl ?? this.relayUrl,
      clientId: clientId ?? this.clientId,
      members: members ?? this.members,
      roomState: clearRoomState ? null : (roomState ?? this.roomState),
      matchedBookId:
          clearMatchedBook ? null : (matchedBookId ?? this.matchedBookId),
      activityMessage:
          clearActivity ? null : (activityMessage ?? this.activityMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class GroupListenController extends ChangeNotifier {
  GroupListenController({
    required VellumAudioHandler audioHandler,
    required this.loadLibraryBooks,
    required this.readSettings,
    WebSocketChannelFactory? channelFactory,
    int Function()? nowEpochMs,
    this.heartbeatInterval = const Duration(seconds: 10),
  })  : _handler = audioHandler,
        _channelFactory = channelFactory ?? WebSocketChannel.connect,
        _nowEpochMs =
            nowEpochMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _localEventSub = _handler.localControlEvents.listen(_onLocalControlEvent);
  }

  final VellumAudioHandler _handler;
  final Future<List<BookWithDetails>> Function() loadLibraryBooks;
  final AppSettings Function() readSettings;
  final WebSocketChannelFactory _channelFactory;
  final int Function() _nowEpochMs;
  final Duration heartbeatInterval;

  final StreamController<GroupListenState> _stateController =
      StreamController<GroupListenState>.broadcast();
  Stream<GroupListenState> get stateStream => _stateController.stream;

  GroupListenState _state = const GroupListenState();
  GroupListenState get state => _state;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSub;
  StreamSubscription<LocalPlaybackControlEvent>? _localEventSub;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;

  int _clockOffsetMs = 0;
  int _reconnectAttempts = 0;
  bool _manualLeave = false;
  bool _disposed = false;
  RoomPlaybackState? _pendingInitialHostState;

  String _newClientId() {
    final rng = math.Random();
    return '${_nowEpochMs().toRadixString(36)}-${rng.nextInt(1 << 20).toRadixString(36)}';
  }

  void _updateState(GroupListenState next) {
    if (_disposed) return;
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
    notifyListeners();
  }

  Future<bool> startRoom({required String relayUrl}) async {
    final snap = _handler.currentSnapshot;
    final book = snap.book;
    if (book == null) {
      _updateState(
        _state.copyWith(errorMessage: 'Open an audiobook before starting a room.'),
      );
      return false;
    }

    final code = generateRoomCode();
    final wsUri = buildRelayWebSocketUri(relayUrl, code);
    if (wsUri == null) {
      _updateState(
        _state.copyWith(
          errorMessage: 'Enter a valid Sync Relay URL in Settings or below.',
        ),
      );
      return false;
    }

    await leaveRoom();
    _manualLeave = false;
    final clientId = _newClientId();
    _pendingInitialHostState = RoomPlaybackState(
      seq: 1,
      bookTitle: book.book.displayTitle,
      totalDurationMs: snap.totalDurationMs,
      playing: snap.isPlaying,
      globalPositionMs: snap.globalPositionMs,
      speed: snap.playbackSpeed,
      chapterIndex: snap.currentChapterIndex,
      chapterTitle: snap.currentChapter?.title,
      positionInChapterMs: snap.positionInChapterMs,
      serverTimeMs: _nowEpochMs(),
    );

    _updateState(
      GroupListenState(
        status: GroupListenStatus.connecting,
        roomCode: code,
        relayUrl: relayUrl.trim(),
        clientId: clientId,
        matchedBookId: book.book.id,
        roomState: _pendingInitialHostState,
      ),
    );
    await _connectSocket();
    return true;
  }

  Future<bool> joinRoom({
    required String inviteInput,
    String? fallbackRelayUrl,
  }) async {
    final parsed = parseRoomInvite(inviteInput);
    if (parsed == null) {
      _updateState(
        _state.copyWith(errorMessage: 'Enter a valid room link or code.'),
      );
      return false;
    }

    final relay = parsed.relayUrl ?? fallbackRelayUrl ?? readSettings().groupRelayUrl;
    if (relay == null || buildRelayWebSocketUri(relay, parsed.roomCode) == null) {
      _updateState(
        _state.copyWith(
          errorMessage: 'Missing Sync Relay URL. Set it in Settings or paste the full room link.',
        ),
      );
      return false;
    }

    await leaveRoom();
    _manualLeave = false;
    _pendingInitialHostState = null;

    _updateState(
      GroupListenState(
        status: GroupListenStatus.connecting,
        roomCode: parsed.roomCode,
        relayUrl: relay.trim(),
        clientId: _newClientId(),
      ),
    );
    await _connectSocket();
    return true;
  }

  Future<void> leaveRoom() async {
    _manualLeave = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _pendingInitialHostState = null;
    _reconnectAttempts = 0;

    if (_channel != null && _state.status == GroupListenStatus.connected) {
      _sendJson({'type': 'leave'});
    }
    await _closeSocket();
    _updateState(const GroupListenState());
  }

  Future<void> selectMatchedBook(
    BookWithDetails book, {
    bool syncToRoom = true,
  }) async {
    if (!_state.isInRoom) return;
    _updateState(_state.copyWith(matchedBookId: book.book.id, clearError: true));

    final currentId = _handler.currentSnapshot.book?.book.id;
    if (currentId != book.book.id) {
      await _handler.runRemoteSync(
        () => _handler.openBook(book, autoPlay: false),
      );
    }

    final roomState = _state.roomState;
    if (syncToRoom && roomState != null) {
      await _applyRemoteState(roomState, isHeartbeat: false);
    }
  }

  Future<void> _connectSocket() async {
    final roomCode = _state.roomCode;
    final relayUrl = _state.relayUrl;
    final clientId = _state.clientId;
    if (roomCode == null || relayUrl == null || clientId == null) return;

    final uri = buildRelayWebSocketUri(relayUrl, roomCode);
    if (uri == null) {
      _updateState(
        _state.copyWith(
          status: GroupListenStatus.idle,
          errorMessage: 'Invalid relay URL.',
        ),
      );
      return;
    }

    await _closeSocket();
    try {
      final channel = _channelFactory(uri);
      _channel = channel;
      await channel.ready;
      if (_disposed || _manualLeave || _channel != channel) return;

      _reconnectAttempts = 0;
      _socketSub = channel.stream.listen(
        _onSocketMessage,
        onError: (_) => _scheduleReconnect(),
        onDone: _scheduleReconnect,
      );

      final name = readSettings().listenerName;
      final snap = _handler.currentSnapshot;
      Map<String, dynamic>? joinState;
      if (_pendingInitialHostState != null) {
        if (snap.book != null && snap.book!.book.id == _state.matchedBookId) {
          _pendingInitialHostState = RoomPlaybackState(
            seq: 1,
            bookTitle: snap.book!.book.displayTitle,
            totalDurationMs: snap.totalDurationMs,
            playing: snap.isPlaying,
            globalPositionMs: snap.globalPositionMs,
            speed: snap.playbackSpeed,
            chapterIndex: snap.currentChapterIndex,
            chapterTitle: snap.currentChapter?.title,
            positionInChapterMs: snap.positionInChapterMs,
            serverTimeMs: _nowEpochMs(),
          );
        }
        joinState = _pendingInitialHostState!.toPayload();
      } else if (_state.roomState != null &&
          snap.book != null &&
          snap.book!.book.id == _state.matchedBookId) {
        joinState = {
          'bookTitle': snap.book!.book.displayTitle,
          'totalDurationMs': snap.totalDurationMs,
          'playing': snap.isPlaying,
          'globalPositionMs': snap.globalPositionMs,
          'speed': snap.playbackSpeed,
          'chapterIndex': snap.currentChapterIndex,
          'chapterTitle': snap.currentChapter?.title,
          'positionInChapterMs': snap.positionInChapterMs,
        };
      }
      _sendJson({'type': 'ping', 'clientTimeMs': _nowEpochMs()});
      _sendJson({
        'type': 'join',
        'clientId': clientId,
        'name': name,
        'state': ?joinState,
      });
      _startHeartbeatTimer();
    } catch (e) {
      _updateState(
        _state.copyWith(
          errorMessage: 'Unable to reach relay: $e',
        ),
      );
      _scheduleReconnect();
    }
  }

  Future<void> _closeSocket() async {
    await _socketSub?.cancel();
    _socketSub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void _scheduleReconnect() {
    if (_disposed || _manualLeave || !_state.isInRoom) return;
    _heartbeatTimer?.cancel();
    if (_reconnectTimer?.isActive == true) return;
    _reconnectAttempts++;
    final delaySec = math.min(8, 1 << math.min(3, _reconnectAttempts - 1));
    _updateState(_state.copyWith(status: GroupListenStatus.reconnecting));
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      _reconnectTimer = null;
      if (!_disposed && !_manualLeave && _state.isInRoom) {
        unawaited(_connectSocket());
      }
    });
  }

  void _startHeartbeatTimer() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      _sendHeartbeatIfLeader();
    });
  }

  void _sendHeartbeatIfLeader() {
    if (_disposed || _state.status != GroupListenStatus.connected) return;
    final matchedId = _state.matchedBookId;
    final snap = _handler.currentSnapshot;
    if (matchedId == null || snap.book?.book.id != matchedId || !snap.isPlaying) {
      return;
    }
    final isLeader = _state.members.isEmpty ||
        _state.members.first.clientId == _state.clientId;
    if (!isLeader) return;

    _sendJson({
      'type': 'heartbeat',
      'clientId': _state.clientId,
      'name': readSettings().listenerName,
      'state': {
        'bookTitle': snap.book!.book.displayTitle,
        'totalDurationMs': snap.totalDurationMs,
        'playing': true,
        'globalPositionMs': snap.globalPositionMs,
        'speed': snap.playbackSpeed,
        'chapterIndex': snap.currentChapterIndex,
        'chapterTitle': snap.currentChapter?.title,
        'positionInChapterMs': snap.positionInChapterMs,
      },
    });
  }

  void _onLocalControlEvent(LocalPlaybackControlEvent event) {
    if (_disposed || _state.status != GroupListenStatus.connected) return;
    final matchedId = _state.matchedBookId;
    final snap = _handler.currentSnapshot;
    if (matchedId == null || snap.book?.book.id != matchedId) return;

    final name = readSettings().listenerName;
    final label = switch (event.kind) {
      LocalControlKind.play => '$name resumed',
      LocalControlKind.pause => '$name paused',
      LocalControlKind.skip =>
        '$name skipped ${(event.deltaSeconds ?? 0) >= 0 ? '+${event.deltaSeconds}s' : '${event.deltaSeconds}s'}',
      LocalControlKind.seek =>
        '$name jumped to ${formatDuration(event.positionInChapterMs ?? event.globalPositionMs)}',
      LocalControlKind.speed =>
        '$name set speed to ${formatPlaybackSpeed(event.playbackSpeed)}',
      LocalControlKind.openBook => '$name switched book',
    };

    final payload = {
      'bookTitle': event.bookTitle ?? snap.book!.book.displayTitle,
      'totalDurationMs': event.totalDurationMs ?? snap.totalDurationMs,
      'playing': event.isPlaying,
      'globalPositionMs': event.globalPositionMs,
      'speed': event.playbackSpeed,
      'chapterIndex': event.chapterIndex ?? snap.currentChapterIndex,
      'chapterTitle': event.chapterTitle ?? snap.currentChapter?.title,
      'positionInChapterMs':
          event.positionInChapterMs ?? snap.positionInChapterMs,
    };

    _sendJson({
      'type': 'update_state',
      'clientId': _state.clientId,
      'name': name,
      'actionLabel': label,
      'state': payload,
    });
    _updateState(_state.copyWith(activityMessage: label, clearError: true));
  }

  Future<void> _onSocketMessage(dynamic raw) async {
    if (_disposed || raw is! String) return;
    final Map<String, dynamic> msg;
    try {
      msg = (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }

    switch (msg['type'] as String?) {
      case 'pong':
        final clientTime = (msg['clientTimeMs'] as num?)?.toInt();
        final serverTime = (msg['serverTimeMs'] as num?)?.toInt();
        if (clientTime != null && serverTime != null) {
          final recv = _nowEpochMs();
          final rtt = math.max(0, recv - clientTime);
          _clockOffsetMs = serverTime + (rtt ~/ 2) - recv;
        }
      case 'welcome':
        _pendingInitialHostState = null;
        final members = _parseMembers(msg['members']);
        final rawState = msg['state'] as Map<String, dynamic>?;
        final roomState =
            rawState == null ? null : RoomPlaybackState.fromMap(rawState);
        _updateState(
          _state.copyWith(
            status: GroupListenStatus.connected,
            members: members,
            roomState: roomState,
            activityMessage: roomState?.actionLabel ?? 'Connected to room',
            clearError: true,
          ),
        );
        if (roomState != null && _state.matchedBookId == null) {
          await _tryAutoMatchAndSync(roomState);
        } else if (roomState != null &&
            roomState.updatedById != _state.clientId) {
          await _applyRemoteState(roomState, isHeartbeat: false);
        }
      case 'presence':
        final members = _parseMembers(msg['members']);
        final message = msg['message'] as String?;
        _updateState(
          _state.copyWith(
            members: members,
            activityMessage: message ?? _state.activityMessage,
          ),
        );
      case 'room_state':
        final rawState = msg['state'] as Map<String, dynamic>?;
        if (rawState == null) return;
        final roomState = RoomPlaybackState.fromMap(rawState);
        final isHeartbeat = msg['isHeartbeat'] == true;
        final prevSeq = _state.roomState?.seq ?? 0;
        if (roomState.seq <= prevSeq && prevSeq > 0) return;
        _updateState(
          _state.copyWith(
            roomState: roomState,
            activityMessage: isHeartbeat
                ? _state.activityMessage
                : (roomState.actionLabel ?? _state.activityMessage),
          ),
        );
        if (_state.matchedBookId == null) {
          await _tryAutoMatchAndSync(roomState);
        } else if (roomState.updatedById != _state.clientId) {
          await _applyRemoteState(roomState, isHeartbeat: isHeartbeat);
        }
    }
  }

  List<RoomMember> _parseMembers(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) RoomMember.fromMap(item.cast<String, dynamic>()),
    ];
  }

  Future<void> _tryAutoMatchAndSync(RoomPlaybackState roomState) async {
    final books = await loadLibraryBooks();
    if (_disposed || !_state.isInRoom) return;
    final candidates = matchLocalBooks(
      books,
      remoteTitle: roomState.bookTitle,
      remoteDurationMs: roomState.totalDurationMs,
    );
    if (candidates.isNotEmpty && candidates.first.isHighConfidence) {
      await selectMatchedBook(candidates.first.book, syncToRoom: true);
    }
  }

  Future<void> _applyRemoteState(
    RoomPlaybackState remote, {
    required bool isHeartbeat,
  }) async {
    final matchedId = _state.matchedBookId;
    if (matchedId == null) return;

    var snap = _handler.currentSnapshot;
    if (snap.book?.book.id != matchedId) {
      final books = await loadLibraryBooks();
      BookWithDetails? targetBook;
      for (final b in books) {
        if (b.book.id == matchedId) {
          targetBook = b;
          break;
        }
      }
      if (targetBook == null || _disposed) return;
      await _handler.runRemoteSync(
        () => _handler.openBook(targetBook!, autoPlay: false),
      );
      snap = _handler.currentSnapshot;
    }

    final localBook = snap.book;
    if (localBook == null || localBook.chapters.isEmpty) return;
    final timeline = snap.timeline ?? BookTimeline(localBook.chapters);
    final targetLocalMs = resolveRemoteLocalGlobalMs(
      timeline,
      remote,
      bookTitle: localBook.book.displayTitle,
      rawAlbum: localBook.book.rawAlbum,
      nowEpochMs: _nowEpochMs(),
      clockOffsetMs: _clockOffsetMs,
    );

    final needSeek = shouldSeekForRemoteSync(
      expectedLocalMs: targetLocalMs,
      currentLocalMs: snap.globalPositionMs,
      isHeartbeat: isHeartbeat,
    );
    final needPlayChange = snap.isPlaying != remote.playing;
    final needSpeedChange =
        (snap.playbackSpeed - remote.speed).abs() >= 0.01;

    if (!needSeek && !needPlayChange && !needSpeedChange) {
      return;
    }

    await _handler.applyRemotePlaybackState(
      playing: remote.playing,
      globalPositionMs: needSeek ? targetLocalMs : null,
      speed: needSpeedChange ? remote.speed : null,
    );
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    unawaited(_localEventSub?.cancel());
    unawaited(_closeSocket());
    unawaited(_stateController.close());
    super.dispose();
  }
}
