import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Abstracts Android's Listening Party foreground keepalive service, Wi-Fi lock,
/// and network-handoff callbacks so tests run cleanly without platform channels.
abstract class PartyKeepaliveBridge {
  void setCallbacks({
    VoidCallback? onNetworkChanged,
    VoidCallback? onLeaveRequested,
  });

  Future<void> syncState({
    required bool active,
    String? roomCode,
    required bool needsFallbackService,
  });

  void dispose();
}

class MethodChannelPartyKeepaliveBridge implements PartyKeepaliveBridge {
  MethodChannelPartyKeepaliveBridge() {
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  static const MethodChannel _channel =
      MethodChannel('dev.vellum.vellum/party_keepalive');

  VoidCallback? _onNetworkChanged;
  VoidCallback? _onLeaveRequested;
  bool _disposed = false;

  @override
  void setCallbacks({
    VoidCallback? onNetworkChanged,
    VoidCallback? onLeaveRequested,
  }) {
    _onNetworkChanged = onNetworkChanged;
    _onLeaveRequested = onLeaveRequested;
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'onNetworkChanged':
        _onNetworkChanged?.call();
      case 'onNotificationLeave':
        _onLeaveRequested?.call();
    }
  }

  @override
  Future<void> syncState({
    required bool active,
    String? roomCode,
    required bool needsFallbackService,
  }) async {
    if (_disposed || kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setKeepaliveState', {
        'active': active,
        'roomCode': roomCode,
        'needsFallbackService': needsFallbackService,
      });
    } on MissingPluginException {
      // Ignore in headless widget/unit tests where MainActivity is absent.
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _onNetworkChanged = null;
    _onLeaveRequested = null;
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    }
  }
}

class NoopPartyKeepaliveBridge implements PartyKeepaliveBridge {
  @override
  void setCallbacks({
    VoidCallback? onNetworkChanged,
    VoidCallback? onLeaveRequested,
  }) {}

  @override
  Future<void> syncState({
    required bool active,
    String? roomCode,
    required bool needsFallbackService,
  }) async {}

  @override
  void dispose() {}
}
