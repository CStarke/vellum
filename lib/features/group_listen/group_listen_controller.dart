import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../player/book_timeline.dart';
import '../player/vellum_audio_handler.dart';
import 'party_keepalive_bridge.dart';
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
    this.remoteActivityMessage,
    this.remoteActivitySeq = 0,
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
  final String? remoteActivityMessage;
  final int remoteActivitySeq;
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
    String? remoteActivityMessage,
    int? remoteActivitySeq,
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
      remoteActivityMessage:
          remoteActivityMessage ?? this.remoteActivityMessage,
      remoteActivitySeq: remoteActivitySeq ?? this.remoteActivitySeq,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

WebSocketChannel _defaultChannelFactory(Uri uri) {
  if (!kIsWeb) {
    return IOWebSocketChannel.connect(
      uri,
      pingInterval: const Duration(seconds: 10),
      connectTimeout: const Duration(seconds: 8),
    );
  }
  return WebSocketChannel.connect(uri);
}

class GroupListenController extends ChangeNotifier {
  GroupListenController({
    required VellumAudioHandler audioHandler,
    required this.loadLibraryBooks,
    required this.readSettings,
    WebSocketChannelFactory? channelFactory,
    PartyKeepaliveBridge? keepaliveBridge,
    int Function()? nowEpochMs,
    this.heartbeatInterval = const Duration(seconds: 10),
    this.pongTimeout = const Duration(seconds: 18),
    this.pausedIdleSleepTimeout = const Duration(hours: 2),
    this.resumeVerifyTimeout = const Duration(seconds: 3),
  })  : _handler = audioHandler,
        _channelFactory = channelFactory ?? _defaultChannelFactory,
        _keepaliveBridge = keepaliveBridge ?? MethodChannelPartyKeepaliveBridge(),
        _nowEpochMs =
            nowEpochMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _localEventSub = _handler.localControlEvents.listen(_onLocalControlEvent);
    _mediaForegroundSub = _handler.mediaForegroundStream.listen(
      (_) => _syncKeepaliveBridge(),
    );
    _keepaliveBridge.setCallbacks(
      onNetworkChanged: () => unawaited(onNetworkChanged()),
      onLeaveRequested: () => unawaited(leaveRoom()),
    );
  }

  final VellumAudioHandler _handler;
  final Future<List<BookWithDetails>> Function() loadLibraryBooks;
  final AppSettings Function() readSettings;
  final WebSocketChannelFactory _channelFactory;
  final PartyKeepaliveBridge _keepaliveBridge;
  final int Function() _nowEpochMs;
  final Duration heartbeatInterval;
  final Duration pongTimeout;
  final Duration pausedIdleSleepTimeout;
  final Duration resumeVerifyTimeout;

  final StreamController<GroupListenState> _stateController =
      StreamController<GroupListenState>.broadcast();
  Stream<GroupListenState> get stateStream => _stateController.stream;

  GroupListenState _state = const GroupListenState();
  GroupListenState get state => _state;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSub;
  StreamSubscription<LocalPlaybackControlEvent>? _localEventSub;
  StreamSubscription<bool>? _mediaForegroundSub;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  Timer? _resumeVerifyTimer;

  int _clockOffsetMs = 0;
  int _reconnectAttempts = 0;
  int _connectGeneration = 0;
  int _lastServerActivityMs = 0;
  int _lastRoomActivityMs = 0;
  int _lastAcceptedSeq = 0;
  bool _isConnecting = false;
  bool _pausedIdleSleeping = false;
  bool _manualLeave = false;
  bool _disposed = false;
  RoomPlaybackState? _pendingInitialHostState;

  @visibleForTesting
  bool get isPausedIdleSleeping => _pausedIdleSleeping;

  String _newClientId() {
    final rng = math.Random();
    return '${_nowEpochMs().toRadixString(36)}-${rng.nextInt(1 << 20).toRadixString(36)}';
  }

  void _syncKeepaliveBridge() {
    if (_disposed) return;
    final active = _state.isInRoom && !_pausedIdleSleeping;
    final needsFallback = active && !_handler.hasMediaForeground;
    unawaited(
      _keepaliveBridge.syncState(
        active: active,
        roomCode: _state.roomCode,
        needsFallbackService: needsFallback,
      ),
    );
  }

  void _markRoomActivity() {
    _lastRoomActivityMs = _nowEpochMs();
    if (_pausedIdleSleeping) {
      _pausedIdleSleeping = false;
      unawaited(_handler.setPartyPausedIdleSleep(false));
      _syncKeepaliveBridge();
    }
  }

  void _updateState(GroupListenState next) {
    if (_disposed) return;
    final wasInRoom = _state.isInRoom;
    final prevRoomCode = _state.roomCode;
    _state = next;
    if (wasInRoom != next.isInRoom) {
      if (!next.isInRoom) {
        _pausedIdleSleeping = false;
        _lastAcceptedSeq = 0;
      } else {
        _lastRoomActivityMs = _nowEpochMs();
      }
      unawaited(_handler.setListeningPartyActive(next.isInRoom));
      _syncKeepaliveBridge();
    } else if (prevRoomCode != next.roomCode && next.isInRoom) {
      _syncKeepaliveBridge();
    }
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
    unawaited(_connectSocket());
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
    unawaited(_connectSocket());
    return true;
  }

  Future<void> leaveRoom() async {
    final wasConnected =
        _channel != null && _state.status == GroupListenStatus.connected;
    _manualLeave = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _connectGeneration++;
    _isConnecting = false;
    _pausedIdleSleeping = false;
    _pendingInitialHostState = null;
    _reconnectAttempts = 0;
    _lastAcceptedSeq = 0;
    _lastServerActivityMs = 0;

    if (wasConnected) {
      _sendJson({'type': 'leave'});
    }
    _updateState(const GroupListenState());
    unawaited(_closeSocket());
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

    final gen = ++_connectGeneration;
    _isConnecting = true;
    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;
    if (_socketSub != null || _channel != null) {
      await _closeSocket();
      if (_disposed || _manualLeave || gen != _connectGeneration) {
        if (gen == _connectGeneration) _isConnecting = false;
        return;
      }
    }

    WebSocketChannel? channel;
    try {
      channel = _channelFactory(uri);
      _channel = channel;
      await channel.ready;
      if (_disposed ||
          _manualLeave ||
          _channel != channel ||
          gen != _connectGeneration) {
        if (gen == _connectGeneration) _isConnecting = false;
        return;
      }

      _isConnecting = false;
      _reconnectAttempts = 0;
      _lastServerActivityMs = _nowEpochMs();
      _socketSub = channel.stream.listen(
        _onSocketMessage,
        onError: (_) {
          if (gen == _connectGeneration) _scheduleReconnect();
        },
        onDone: () {
          if (gen == _connectGeneration) _scheduleReconnect();
        },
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
      if (_disposed ||
          _manualLeave ||
          _channel != channel ||
          gen != _connectGeneration) {
        if (gen == _connectGeneration) _isConnecting = false;
        return;
      }
      _isConnecting = false;
      final showError = _state.roomState == null || _reconnectAttempts >= 2;
      if (showError) {
        _updateState(
          _state.copyWith(
            errorMessage: _formatRelayError(
              e,
              relayUrl.isNotEmpty ? relayUrl : uri.host,
            ),
          ),
        );
      }
      _scheduleReconnect();
    }
  }

  static String _formatRelayError(Object error, String enteredUrl) {
    final text = error.toString();
    if (text.contains('Failed host lookup') ||
        text.contains('No address associated with hostname')) {
      return "Can't reach $enteredUrl. Check your Sync relay URL link, your internet connection, or switch off restricted public Wi-Fi.";
    }
    return 'Unable to reach relay: $text';
  }

  Future<void> _closeSocket() async {
    final sub = _socketSub;
    final channel = _channel;
    _socketSub = null;
    _channel = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    if (channel != null) {
      try {
        await channel.sink.close().timeout(const Duration(milliseconds: 500));
      } catch (_) {}
    }
  }

  void _scheduleReconnect({bool clearError = false}) {
    if (_disposed || _manualLeave || !_state.isInRoom) return;
    _heartbeatTimer?.cancel();
    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;
    _connectGeneration++;
    _isConnecting = false;
    unawaited(_closeSocket());
    if (_reconnectTimer?.isActive == true) return;
    _reconnectAttempts++;
    final delaySec = math.min(8, 1 << math.min(3, _reconnectAttempts - 1));
    _updateState(
      _state.copyWith(
        status: GroupListenStatus.reconnecting,
        clearError: clearError,
      ),
    );
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      _reconnectTimer = null;
      if (!_disposed && !_manualLeave && _state.isInRoom && !_pausedIdleSleeping) {
        unawaited(_connectSocket());
      }
    });
  }

  void _startHeartbeatTimer() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      _sendKeepaliveOrHeartbeat();
    });
  }

  Future<void> onNetworkChanged() async {
    if (_disposed || _manualLeave || !_state.isInRoom || _pausedIdleSleeping) {
      return;
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    await _connectSocket();
  }

  Future<void> onAppResumed() async {
    if (_disposed || _manualLeave || !_state.isInRoom) return;
    if (_pausedIdleSleeping) {
      _markRoomActivity();
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      _reconnectAttempts = 0;
      await _connectSocket();
      return;
    }
    _markRoomActivity();
    if (_isConnecting) return;
    if (_state.status == GroupListenStatus.reconnecting || _channel == null) {
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      _reconnectAttempts = 0;
      await _connectSocket();
      return;
    }
    if (_state.status == GroupListenStatus.connected) {
      final baselineActivityMs = _lastServerActivityMs;
      _sendJson({'type': 'ping', 'clientTimeMs': _nowEpochMs()});
      _resumeVerifyTimer?.cancel();
      _resumeVerifyTimer = Timer(resumeVerifyTimeout, () {
        _resumeVerifyTimer = null;
        if (_disposed ||
            _manualLeave ||
            _isConnecting ||
            _state.status != GroupListenStatus.connected) {
          return;
        }
        if (_lastServerActivityMs == baselineActivityMs) {
          _scheduleReconnect(clearError: true);
        }
      });
    }
  }

  void _sendKeepaliveOrHeartbeat() {
    if (_disposed || !_state.isInRoom) return;
    final snap = _handler.currentSnapshot;
    final anyPlaying =
        snap.isPlaying || (_state.roomState?.playing ?? false);
    if (anyPlaying) {
      _markRoomActivity();
    } else if (!_pausedIdleSleeping &&
        _lastRoomActivityMs > 0 &&
        _nowEpochMs() - _lastRoomActivityMs >=
            pausedIdleSleepTimeout.inMilliseconds) {
      _pausedIdleSleeping = true;
      unawaited(_handler.setPartyPausedIdleSleep(true));
      _syncKeepaliveBridge();
      return;
    }

    if (_pausedIdleSleeping || _state.status != GroupListenStatus.connected) {
      return;
    }

    final now = _nowEpochMs();
    if (_lastServerActivityMs > 0 &&
        now - _lastServerActivityMs > pongTimeout.inMilliseconds) {
      _scheduleReconnect(clearError: true);
      return;
    }

    final matchedId = _state.matchedBookId;
    String? leaderId;
    for (final m in _state.members) {
      if (m.online) {
        leaderId = m.clientId;
        break;
      }
    }
    leaderId ??= _state.members.isEmpty ? null : _state.members.first.clientId;
    final isLeader = leaderId == null || leaderId == _state.clientId;
    if (isLeader &&
        snap.isPlaying &&
        matchedId != null &&
        snap.book?.book.id == matchedId) {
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
      return;
    }
    _sendJson({'type': 'ping', 'clientTimeMs': now});
  }

  void _onLocalControlEvent(LocalPlaybackControlEvent event) {
    if (_disposed || !_state.isInRoom) return;
    _markRoomActivity();
    if (_state.status != GroupListenStatus.connected) return;
    final matchedId = _state.matchedBookId;
    final snap = _handler.currentSnapshot;
    if (matchedId == null || snap.book?.book.id != matchedId) return;

    if (event.kind == LocalControlKind.play && event.fromInterruptionHold) {
      final roomState = _state.roomState;
      if (roomState != null) {
        if (event.isAutoResume || roomState.playing) {
          // Catch this listener back up to the live party instead of pulling
          // everyone else backward to their pre-interruption spot.
          unawaited(_applyRemoteState(roomState, isHeartbeat: false));
          return;
        }
        unawaited(_catchUpAndBroadcastResume(roomState));
        return;
      }
    }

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

    _lastServerActivityMs = _nowEpochMs();
    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;

    switch (msg['type'] as String?) {
      case 'pong':
        final clientTime = (msg['clientTimeMs'] as num?)?.toInt();
        final serverTime = (msg['serverTimeMs'] as num?)?.toInt();
        if (clientTime != null && serverTime != null) {
          final recv = _nowEpochMs();
          final rtt = math.max(0, recv - clientTime);
          _clockOffsetMs = serverTime + (rtt ~/ 2) - recv;
        }
      case 'ack':
        final ackSeq = (msg['seq'] as num?)?.toInt();
        if (ackSeq != null && ackSeq > _lastAcceptedSeq) {
          _lastAcceptedSeq = ackSeq;
        }
      case 'welcome':
        _pendingInitialHostState = null;
        final members = _parseMembers(msg['members']);
        final rawState = msg['state'] as Map<String, dynamic>?;
        final roomState =
            rawState == null ? null : RoomPlaybackState.fromMap(rawState);
        _lastAcceptedSeq = roomState?.seq ?? 0;
        if (roomState?.playing == true) {
          _markRoomActivity();
        }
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
        final hasRemoteMsg = message != null && message.trim().isNotEmpty;
        _updateState(
          _state.copyWith(
            members: members,
            activityMessage: hasRemoteMsg ? message : _state.activityMessage,
            remoteActivityMessage:
                hasRemoteMsg ? message : _state.remoteActivityMessage,
            remoteActivitySeq: hasRemoteMsg
                ? _state.remoteActivitySeq + 1
                : _state.remoteActivitySeq,
            clearError: true,
          ),
        );
      case 'room_state':
        final rawState = msg['state'] as Map<String, dynamic>?;
        if (rawState == null) return;
        final roomState = RoomPlaybackState.fromMap(rawState);
        final isHeartbeat = msg['isHeartbeat'] == true;
        if (roomState.seq <= _lastAcceptedSeq && _lastAcceptedSeq > 0) return;
        _lastAcceptedSeq = roomState.seq;
        if (!isHeartbeat || roomState.playing) {
          _markRoomActivity();
        }
        final remoteAction = (!isHeartbeat &&
                roomState.updatedById != _state.clientId &&
                roomState.actionLabel != null &&
                roomState.actionLabel!.trim().isNotEmpty)
            ? roomState.actionLabel
            : null;
        _updateState(
          _state.copyWith(
            roomState: roomState,
            activityMessage: isHeartbeat
                ? _state.activityMessage
                : (roomState.actionLabel ?? _state.activityMessage),
            remoteActivityMessage:
                remoteAction ?? _state.remoteActivityMessage,
            remoteActivitySeq: remoteAction != null
                ? _state.remoteActivitySeq + 1
                : _state.remoteActivitySeq,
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

  Future<void> _catchUpAndBroadcastResume(RoomPlaybackState roomState) async {
    await _applyRemoteState(roomState, isHeartbeat: false, forcePlay: true);
    if (_disposed || _state.status != GroupListenStatus.connected) return;
    final snap = _handler.currentSnapshot;
    if (snap.book == null) return;
    final name = readSettings().listenerName;
    final label = '$name resumed';
    _sendJson({
      'type': 'update_state',
      'clientId': _state.clientId,
      'name': name,
      'actionLabel': label,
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
    _updateState(_state.copyWith(activityMessage: label, clearError: true));
  }

  Future<void> _applyRemoteState(
    RoomPlaybackState remote, {
    required bool isHeartbeat,
    bool forcePlay = false,
  }) async {
    if (!forcePlay && _handler.isHeldByInterruption) return;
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
    final desiredPlaying = forcePlay || remote.playing;
    final needPlayChange = snap.isPlaying != desiredPlaying;
    final needSpeedChange =
        (snap.playbackSpeed - remote.speed).abs() >= 0.01;

    if (!needSeek && !needPlayChange && !needSpeedChange) {
      return;
    }

    await _handler.applyRemotePlaybackState(
      playing: desiredPlaying,
      globalPositionMs: needSeek ? targetLocalMs : null,
      speed: needSpeedChange ? remote.speed : null,
    );
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (_) {
      if (!_manualLeave && _state.status == GroupListenStatus.connected) {
        _scheduleReconnect();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _keepaliveBridge.syncState(
      active: false,
      roomCode: null,
      needsFallbackService: false,
    );
    _keepaliveBridge.dispose();
    if (_state.isInRoom) {
      unawaited(_handler.setListeningPartyActive(false));
    }
    _reconnectTimer?.cancel();
    _resumeVerifyTimer?.cancel();
    _heartbeatTimer?.cancel();
    unawaited(_localEventSub?.cancel());
    unawaited(_mediaForegroundSub?.cancel());
    unawaited(_closeSocket());
    unawaited(_stateController.close());
    super.dispose();
  }
}
