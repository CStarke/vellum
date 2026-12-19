import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/debug_log.dart';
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
    this.welcomeTimeout = const Duration(seconds: 10),
  })  : _handler = audioHandler,
        _channelFactory = channelFactory ?? _defaultChannelFactory,
        _keepaliveBridge = keepaliveBridge ?? MethodChannelPartyKeepaliveBridge(),
        _nowEpochMs =
            nowEpochMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _localEventSub = _handler.localControlEvents.listen(_onLocalControlEvent);
    _keepaliveBridge.setCallbacks(
      onNetworkChanged: () => unawaited(onNetworkChanged()),
    );
    // Swiping Vellum away from Recents counts as closing the app: tell the
    // room we left so everyone else sees it immediately.
    _handler.setBeforeTaskRemoved(() async {
      if (_state.isInRoom) await leaveRoom(awaitClose: true);
    });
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
  final Duration welcomeTimeout;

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
  Timer? _resumeVerifyTimer;
  Timer? _welcomeTimer;

  /// Serializes incoming socket messages so async handlers never interleave.
  Future<void> _messageQueue = Future.value();

  /// True once this room session has received a welcome, so later welcomes
  /// are reported as reconnects.
  bool _hasBeenWelcomed = false;

  /// Room book (title|duration) last tried by [_tryAutoMatchAndSync].
  String? _lastAutoMatchKey;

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
    unawaited(_keepaliveBridge.syncState(active: active));
  }

  void _markRoomActivity() {
    _lastRoomActivityMs = _nowEpochMs();
    if (_pausedIdleSleeping) {
      _pausedIdleSleeping = false;
      vlog('party', 'Waking from paused idle sleep');
      unawaited(_handler.setPartyPausedIdleSleep(false));
      _syncKeepaliveBridge();
    }
  }

  void _updateState(GroupListenState next) {
    if (_disposed) return;
    final wasInRoom = _state.isInRoom;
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
    _hasBeenWelcomed = false;
    final clientId = _newClientId();
    _pendingInitialHostState = _initialStateFromSnapshot(snap);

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
    _hasBeenWelcomed = false;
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

  /// Leaves the room: tells the relay (so everyone else sees it immediately),
  /// closes the socket, and resets to idle.
  ///
  /// Local state resets synchronously. With [awaitClose], the returned future
  /// also waits (bounded) for the socket to flush the leave and close, which
  /// matters when the app is about to be killed.
  Future<void> leaveRoom({String? errorMessage, bool awaitClose = false}) async {
    final hadSocket = _channel != null;
    if (_state.isInRoom) vlog('party', 'Leaving room ${_state.roomCode}');
    _manualLeave = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;
    _welcomeTimer?.cancel();
    _welcomeTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _connectGeneration++;
    _isConnecting = false;
    _pausedIdleSleeping = false;
    _pendingInitialHostState = null;
    _reconnectAttempts = 0;
    _lastAcceptedSeq = 0;
    _lastServerActivityMs = 0;
    _hasBeenWelcomed = false;
    _lastAutoMatchKey = null;

    if (hadSocket) {
      _sendJson({'type': 'leave'});
    }
    _updateState(GroupListenState(errorMessage: errorMessage));
    final closing = _closeSocket();
    if (awaitClose) {
      await closing;
    } else {
      unawaited(closing);
    }
  }

  Future<void> selectMatchedBook(
    BookWithDetails book, {
    bool syncToRoom = true,
  }) async {
    if (!_state.isInRoom) return;
    _updateState(_state.copyWith(matchedBookId: book.book.id, clearError: true));

    final currentId = _handler.currentSnapshot.book?.book.id;
    if (currentId != book.book.id) {
      await _handler.openBook(book, autoPlay: false, fromRemoteSync: true);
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
    _welcomeTimer?.cancel();
    _welcomeTimer = null;
    if (_state.status == GroupListenStatus.connected) {
      _updateState(_state.copyWith(status: GroupListenStatus.reconnecting));
    }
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
      // Backoff resets on welcome, not here: a relay that accepts sockets and
      // then drops them must not cause a tight reconnect loop.
      _lastServerActivityMs = _nowEpochMs();
      _socketSub = channel.stream.listen(
        (raw) {
          if (gen != _connectGeneration) return;
          // Any traffic proves liveness, even before the queued handler runs.
          _lastServerActivityMs = _nowEpochMs();
          _messageQueue = _messageQueue
              .then((_) => gen == _connectGeneration ? _onSocketMessage(raw) : null)
              .catchError((Object e, StackTrace _) {
            vlog('party', 'Handling relay message failed', e);
          });
        },
        onError: (Object e) {
          if (gen != _connectGeneration) return;
          _scheduleReconnect();
          vlog('party', 'Socket error', e);
        },
        onDone: () {
          if (gen != _connectGeneration) return;
          final closedChannel = channel;
          _scheduleReconnect();
          vlog('party', 'Socket closed by relay (${_describeClose(closedChannel)})');
        },
      );

      final name = readSettings().listenerName;
      final snap = _handler.currentSnapshot;
      Map<String, dynamic>? joinState;
      if (_pendingInitialHostState != null) {
        if (snap.book != null && snap.book!.book.id == _state.matchedBookId) {
          _pendingInitialHostState = _initialStateFromSnapshot(snap);
        }
        joinState = _pendingInitialHostState!.toPayload();
      } else if (_state.roomState != null &&
          snap.book != null &&
          snap.book!.book.id == _state.matchedBookId) {
        joinState = _statePayloadFromSnapshot(snap);
      }
      _sendJson({'type': 'ping', 'clientTimeMs': _nowEpochMs()});
      _sendJson({
        'type': 'join',
        'clientId': clientId,
        'name': name,
        'state': ?joinState,
      });
      _startHeartbeatTimer();
      // The pong watchdog only runs once connected; guard the handshake too.
      _welcomeTimer?.cancel();
      _welcomeTimer = Timer(welcomeTimeout, () {
        _welcomeTimer = null;
        if (gen == _connectGeneration &&
            !_manualLeave &&
            _state.status != GroupListenStatus.connected) {
          vlog('party', 'No welcome within ${welcomeTimeout.inSeconds}s');
          _scheduleReconnect();
        }
      });
    } catch (e) {
      if (_disposed ||
          _manualLeave ||
          _channel != channel ||
          gen != _connectGeneration) {
        if (gen == _connectGeneration) _isConnecting = false;
        return;
      }
      _isConnecting = false;
      vlog('party', 'Connect failed (attempt ${_reconnectAttempts + 1})', e);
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

  static String _describeClose(WebSocketChannel? channel) {
    try {
      return 'code ${channel?.closeCode}, ${channel?.closeReason ?? 'no reason'}';
    } catch (_) {
      return 'close code unavailable';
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
    } catch (e) {
      vlog('party', 'Cancelling the socket listener failed', e);
    }
    if (channel != null) {
      try {
        await channel.sink.close().timeout(const Duration(milliseconds: 500));
      } catch (_) {
        // Expected on a dead network: the close handshake can't complete, and
        // the socket is already detached from this controller.
      }
    }
  }

  void _scheduleReconnect({bool clearError = false}) {
    if (_disposed || _manualLeave || !_state.isInRoom) return;
    _heartbeatTimer?.cancel();
    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;
    _welcomeTimer?.cancel();
    _welcomeTimer = null;
    _connectGeneration++;
    _isConnecting = false;
    unawaited(_closeSocket());
    if (_reconnectTimer?.isActive == true) return;
    _reconnectAttempts++;
    final delaySec = math.min(8, 1 << math.min(3, _reconnectAttempts - 1));
    vlog('party', 'Reconnecting in ${delaySec}s (attempt $_reconnectAttempts)');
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

  /// Called by Android when the default network changes (Wi-Fi <-> cellular,
  /// validation flips) and once when the callback is first registered.
  ///
  /// A healthy socket is never torn down here: it is verified with a ping and
  /// only replaced if the relay stays silent.
  Future<void> onNetworkChanged() async {
    if (_disposed || _manualLeave || !_state.isInRoom || _pausedIdleSleeping) {
      return;
    }
    vlog('party', 'Network changed; verifying connection');
    await _verifyOrReconnect();
  }

  Future<void> onAppResumed() async {
    if (_disposed || _manualLeave || !_state.isInRoom) return;
    final wasSleeping = _pausedIdleSleeping;
    _markRoomActivity();
    if (wasSleeping) {
      _reconnectNow();
      return;
    }
    await _verifyOrReconnect();
  }

  Future<void> _verifyOrReconnect() async {
    if (_isConnecting) return;
    if (_state.status == GroupListenStatus.connected && _channel != null) {
      _verifyConnection();
      return;
    }
    _reconnectNow();
  }

  void _reconnectNow() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    unawaited(_connectSocket());
  }

  /// Pings the relay and reconnects if nothing comes back within
  /// [resumeVerifyTimeout].
  void _verifyConnection() {
    final baselineActivityMs = _lastServerActivityMs;
    _sendPing();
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
        vlog('party', 'Relay did not answer verify ping; reconnecting');
        _scheduleReconnect(clearError: true);
      }
    });
  }

  /// Pings carry the last room `seq` we applied so the relay can resend any
  /// state change we missed (e.g. a dropped "resume" while backgrounded).
  void _sendPing() {
    _sendJson({
      'type': 'ping',
      'clientTimeMs': _nowEpochMs(),
      if (_state.status == GroupListenStatus.connected) 'lastSeq': _lastAcceptedSeq,
    });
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
      vlog('party', 'Paused for ${pausedIdleSleepTimeout.inMinutes} min; releasing locks');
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
      vlog(
        'party',
        'Relay silent for ${(now - _lastServerActivityMs) ~/ 1000}s; reconnecting',
      );
      _scheduleReconnect(clearError: true);
      return;
    }

    // Always ping: it keeps the relay's liveness check happy, refreshes the
    // clock offset, and triggers catch-up if we missed a state change.
    _sendPing();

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
        'state': _statePayloadFromSnapshot(snap, playing: true),
      });
    }
  }

  void _onLocalControlEvent(LocalPlaybackControlEvent event) {
    if (_disposed || !_state.isInRoom) return;
    _markRoomActivity();
    if (_state.status != GroupListenStatus.connected) {
      // The party is the source of truth: offline changes are not sent, and
      // reconnecting moves this listener back to wherever the party is.
      _updateState(
        _state.copyWith(
          activityMessage: "Offline — you'll rejoin the party when reconnected",
        ),
      );
      return;
    }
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
      'chapterCount': ?snap.book?.chapters.length,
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
    if (_disposed || _manualLeave || raw is! String) return;
    final Map<String, dynamic> msg;
    try {
      msg = (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (e) {
      vlog('party', 'Ignored malformed relay message', e);
      return;
    }

    _resumeVerifyTimer?.cancel();
    _resumeVerifyTimer = null;

    switch (msg['type'] as String?) {
      case 'room_not_found':
        final code = _state.roomCode ?? 'that room';
        vlog('party', 'Relay says room $code was not found');
        await leaveRoom(
          errorMessage:
              "Room $code doesn't exist or the party has ended. Check the code or ask for a new link.",
        );
        return;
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
        _welcomeTimer?.cancel();
        _welcomeTimer = null;
        _reconnectAttempts = 0;
        _pendingInitialHostState = null;
        final isReconnect = _hasBeenWelcomed;
        _hasBeenWelcomed = true;
        vlog('party', isReconnect ? 'Reconnected' : 'Joined room ${_state.roomCode}');
        _lastAutoMatchKey = null;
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
            activityMessage: isReconnect
                ? 'Reconnected — synced to the party'
                : (roomState?.actionLabel ?? 'Connected to room'),
            clearError: true,
          ),
        );
        // The party is the source of truth: always move this listener to
        // where the room is, even if they were the last to update it.
        if (roomState != null && _state.matchedBookId == null) {
          await _tryAutoMatchAndSync(roomState);
        } else if (roomState != null) {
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

  /// Auto-matches the room's book against the local library.
  ///
  /// Loading the library is expensive (every chapter and bookmark), and
  /// heartbeats arrive every 10s, so each distinct room book is tried once per
  /// connection. A new welcome (reconnect) or a different room book retries;
  /// the user can always pick a book manually.
  Future<void> _tryAutoMatchAndSync(RoomPlaybackState roomState) async {
    final key = '${roomState.bookTitle}|${roomState.totalDurationMs}';
    if (key == _lastAutoMatchKey) return;
    _lastAutoMatchKey = key;
    final List<BookWithDetails> books;
    try {
      books = await loadLibraryBooks();
    } catch (_) {
      // Let the next room update retry; the message queue logs the error.
      if (_lastAutoMatchKey == key) _lastAutoMatchKey = null;
      rethrow;
    }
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
      'state': _statePayloadFromSnapshot(snap, playing: true),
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
      await _handler.openBook(
        targetBook,
        autoPlay: false,
        fromRemoteSync: true,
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

  /// Room-state payload describing this listener's current playback. The
  /// snapshot must have a book.
  Map<String, dynamic> _statePayloadFromSnapshot(
    ActivePlaybackSnapshot snap, {
    bool? playing,
  }) {
    final book = snap.book!;
    return {
      'bookTitle': book.book.displayTitle,
      'totalDurationMs': snap.totalDurationMs,
      'playing': playing ?? snap.isPlaying,
      'globalPositionMs': snap.globalPositionMs,
      'speed': snap.playbackSpeed,
      'chapterIndex': snap.currentChapterIndex,
      'chapterTitle': snap.currentChapter?.title,
      'positionInChapterMs': snap.positionInChapterMs,
      'chapterCount': book.chapters.length,
    };
  }

  /// The state a host proposes when creating a room (seq 1).
  RoomPlaybackState _initialStateFromSnapshot(ActivePlaybackSnapshot snap) {
    return RoomPlaybackState(
      seq: 1,
      bookTitle: snap.book!.book.displayTitle,
      totalDurationMs: snap.totalDurationMs,
      playing: snap.isPlaying,
      globalPositionMs: snap.globalPositionMs,
      speed: snap.playbackSpeed,
      chapterIndex: snap.currentChapterIndex,
      chapterTitle: snap.currentChapter?.title,
      positionInChapterMs: snap.positionInChapterMs,
      chapterCount: snap.book!.chapters.length,
      serverTimeMs: _nowEpochMs(),
    );
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (e) {
      vlog('party', 'Sending ${payload['type']} failed', e);
      if (!_manualLeave && _state.status == GroupListenStatus.connected) {
        _scheduleReconnect();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _keepaliveBridge.syncState(active: false);
    _keepaliveBridge.dispose();
    if (_state.isInRoom) {
      unawaited(_handler.setListeningPartyActive(false));
    }
    _handler.setBeforeTaskRemoved(null);
    _reconnectTimer?.cancel();
    _resumeVerifyTimer?.cancel();
    _welcomeTimer?.cancel();
    _heartbeatTimer?.cancel();
    unawaited(_localEventSub?.cancel());
    unawaited(_closeSocket());
    unawaited(_stateController.close());
    super.dispose();
  }
}
