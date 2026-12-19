import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Lightweight local WebSocket sync relay matching `relay/src/index.ts` for
/// unit/integration tests and optional same-Wi-Fi listening without Cloudflare.
///
/// Mirrors the production protocol (ping `lastSeq` catch-up, `room_not_found`,
/// same-client socket eviction, heartbeat-can't-unpause). It does NOT model the
/// production liveness sweep or reconnect grace window: disconnects here are
/// immediate.
class LocalGroupListenRelay {
  LocalGroupListenRelay();

  HttpServer? _server;
  final Map<String, _RelayRoom> _rooms = {};

  int get port => _server?.port ?? 0;
  Uri get wsBaseUri => Uri.parse('ws://127.0.0.1:$port');

  Future<int> start({
    InternetAddress? address,
    int port = 0,
  }) async {
    _server = await HttpServer.bind(
      address ?? InternetAddress.loopbackIPv4,
      port,
    );
    _server!.listen(_handleRequest);
    return _server!.port;
  }

  Future<void> stop() async {
    for (final room in _rooms.values.toList()) {
      for (final client in [...room.clients]) {
        await client.socket.close();
      }
      room.clients.clear();
    }
    _rooms.clear();
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final uri = req.uri;
    if (uri.path == '/health') {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true, 'service': 'vellum-local-relay'}));
      await req.response.close();
      return;
    }

    if (uri.path == '/ws' && WebSocketTransformer.isUpgradeRequest(req)) {
      final rawRoom = uri.queryParameters['room'] ?? '';
      final roomCode = rawRoom.trim().toUpperCase();
      if (roomCode.length < 4) {
        req.response.statusCode = HttpStatus.badRequest;
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      final room = _rooms.putIfAbsent(roomCode, () => _RelayRoom());
      final client = _RelayClient(socket: ws);
      room.clients.add(client);

      ws.listen(
        (data) {
          if (data is String) {
            _handleMessage(roomCode, room, client, data);
          }
        },
        onDone: () => _handleDisconnect(roomCode, room, client),
        onError: (_) => _handleDisconnect(roomCode, room, client),
      );
      return;
    }

    req.response.statusCode = HttpStatus.notFound;
    await req.response.close();
  }

  void _handleMessage(
    String roomCode,
    _RelayRoom room,
    _RelayClient sender,
    String raw,
  ) {
    final Map<String, dynamic> msg;
    try {
      msg = (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final type = msg['type'] as String?;

    if (type == 'ping') {
      _send(sender.socket, {
        'type': 'pong',
        'clientTimeMs': msg['clientTimeMs'] ?? now,
        'serverTimeMs': now,
      });
      // Catch-up: resend the room state if this joined client missed a change.
      final lastSeq = (msg['lastSeq'] as num?)?.toInt();
      final state = room.state;
      if (lastSeq != null &&
          sender.clientId != null &&
          state != null &&
          ((state['seq'] as int?) ?? 0) > lastSeq) {
        _send(sender.socket, {
          'type': 'room_state',
          'isHeartbeat': false,
          'catchUp': true,
          'state': state,
          'serverTimeMs': now,
        });
      }
      return;
    }

    if (type == 'join') {
      final clientId = (msg['clientId'] as String?) ?? '';
      final name = ((msg['name'] as String?) ?? '').trim();
      if (clientId.isEmpty) return;

      final incoming = msg['state'] as Map<String, dynamic>?;
      final canCreate = incoming != null && incoming['bookTitle'] is String;
      if (room.state == null && !canCreate) {
        _send(sender.socket, {'type': 'room_not_found', 'serverTimeMs': now});
        room.clients.remove(sender);
        if (room.clients.isEmpty) _rooms.remove(roomCode);
        unawaited(sender.socket.close(4004, 'Room not found'));
        return;
      }

      // Evict older sockets for the same client (half-open after a network switch).
      var wasAlreadyListed = false;
      for (final other in [...room.clients]) {
        if (other != sender && other.clientId == clientId) {
          wasAlreadyListed = true;
          room.clients.remove(other);
          unawaited(other.socket.close(4001, 'Replaced by a newer connection'));
        }
      }

      sender.clientId = clientId;
      sender.name = name.isEmpty ? 'Listener' : name;

      if (room.state == null && canCreate) {
        room.state = <String, dynamic>{
          'seq': 1,
          'bookTitle': incoming['bookTitle'],
          'totalDurationMs': incoming['totalDurationMs'] ?? 0,
          'playing': incoming['playing'] == true,
          'globalPositionMs': incoming['globalPositionMs'] ?? 0,
          'speed': (incoming['speed'] as num?)?.toDouble() ?? 1.0,
          'chapterIndex': incoming['chapterIndex'],
          'chapterTitle': incoming['chapterTitle'],
          'positionInChapterMs': incoming['positionInChapterMs'],
          'chapterCount': incoming['chapterCount'],
          'updatedById': clientId,
          'updatedByName': sender.name,
          'actionLabel': '${sender.name} started room',
          'serverTimeMs': now,
        };
      }

      final members = room.members;
      _send(sender.socket, {
        'type': 'welcome',
        'clientId': clientId,
        'memberCount': members.length,
        'members': members,
        'state': room.state,
        'serverTimeMs': now,
      });
      room.broadcast(
        {
          'type': 'presence',
          'memberCount': members.length,
          'members': members,
          'message': wasAlreadyListed ? null : '${sender.name} joined',
          'serverTimeMs': now,
        },
        except: sender,
      );
      return;
    }

    if (type == 'update_state' || type == 'heartbeat') {
      final incoming = msg['state'] as Map<String, dynamic>?;
      if (incoming == null || incoming['bookTitle'] is! String) return;
      final isHeartbeat = type == 'heartbeat';
      final prev = room.state;
      // A heartbeat must never un-pause a paused room (it raced a pause).
      if (isHeartbeat && prev != null && prev['playing'] != true) {
        _send(sender.socket, {
          'type': 'ack',
          'seq': prev['seq'],
          'serverTimeMs': now,
        });
        return;
      }
      final nextSeq = ((prev?['seq'] as int?) ?? 0) + 1;
      final String? actionLabel;
      if (isHeartbeat) {
        actionLabel = prev?['actionLabel'] as String?;
      } else {
        actionLabel =
            (msg['actionLabel'] as String?) ?? '${sender.name} updated playback';
      }
      final nextState = <String, dynamic>{
        'seq': nextSeq,
        'bookTitle': incoming['bookTitle'],
        'totalDurationMs':
            incoming['totalDurationMs'] ?? prev?['totalDurationMs'] ?? 0,
        'playing': incoming['playing'] == true,
        'globalPositionMs': incoming['globalPositionMs'] ?? 0,
        'speed': (incoming['speed'] as num?)?.toDouble() ?? 1.0,
        'chapterIndex': incoming['chapterIndex'] ?? prev?['chapterIndex'],
        'chapterTitle': incoming['chapterTitle'] ?? prev?['chapterTitle'],
        'positionInChapterMs':
            incoming['positionInChapterMs'] ?? prev?['positionInChapterMs'],
        'chapterCount': incoming['chapterCount'],
        'updatedById': sender.clientId ?? msg['clientId'],
        'updatedByName': sender.name ?? msg['name'] ?? 'Listener',
        'actionLabel': actionLabel,
        'serverTimeMs': now,
      };
      room.state = nextState;

      room.broadcast(
        {
          'type': 'room_state',
          'isHeartbeat': isHeartbeat,
          'state': nextState,
          'serverTimeMs': now,
        },
        except: sender,
      );
      _send(sender.socket, {
        'type': 'ack',
        'seq': nextSeq,
        'serverTimeMs': now,
      });
      return;
    }

    if (type == 'leave') {
      unawaited(sender.socket.close());
      _handleDisconnect(roomCode, room, sender);
    }
  }

  void _handleDisconnect(
    String roomCode,
    _RelayRoom room,
    _RelayClient sender,
  ) {
    if (!room.clients.remove(sender)) return;
    if (room.clients.isEmpty) {
      _rooms.remove(roomCode);
      return;
    }
    final members = room.members;
    room.broadcast({
      'type': 'presence',
      'memberCount': members.length,
      'members': members,
      'message': sender.name != null ? '${sender.name} left' : null,
      'serverTimeMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static void _send(WebSocket socket, Map<String, dynamic> payload) {
    try {
      socket.add(jsonEncode(payload));
    } catch (_) {
      // Socket already closed; onDone removes the client.
    }
  }
}

class _RelayRoom {
  final List<_RelayClient> clients = [];
  Map<String, dynamic>? state;

  List<Map<String, String>> get members => [
        for (final c in clients)
          if (c.clientId != null)
            {'clientId': c.clientId!, 'name': c.name ?? 'Listener'},
      ];

  void broadcast(Map<String, dynamic> payload, {_RelayClient? except}) {
    final encoded = jsonEncode(payload);
    for (final c in clients) {
      if (c == except) continue;
      try {
        c.socket.add(encoded);
      } catch (_) {
        // Socket already closed; onDone removes the client.
      }
    }
  }
}

class _RelayClient {
  _RelayClient({required this.socket});

  final WebSocket socket;
  String? clientId;
  String? name;
}

Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.tryParse(args.first) ?? 8787 : 8787;
  final relay = LocalGroupListenRelay();
  final boundPort = await relay.start(
    address: InternetAddress.anyIPv4,
    port: port,
  );
  stdout.writeln('Vellum local sync relay listening on ws://0.0.0.0:$boundPort/ws');
}
