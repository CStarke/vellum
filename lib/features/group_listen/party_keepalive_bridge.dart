import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/utils/debug_log.dart';

/// Abstracts Android's Listening Party keepalive (wake lock, Wi-Fi lock and
/// network-handoff callbacks; see `PartyKeepaliveController.kt`) so tests run
/// cleanly without platform channels.
abstract class PartyKeepaliveBridge {
  void setCallbacks({VoidCallback? onNetworkChanged});

  Future<void> syncState({required bool active});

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
  bool _disposed = false;

  @override
  void setCallbacks({VoidCallback? onNetworkChanged}) {
    _onNetworkChanged = onNetworkChanged;
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'onNetworkChanged':
        _onNetworkChanged?.call();
    }
  }

  @override
  Future<void> syncState({required bool active}) async {
    if (_disposed || kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setKeepaliveState', {
        'active': active,
      });
    } on MissingPluginException {
      // Ignore in headless widget/unit tests where MainActivity is absent.
    } catch (e) {
      vlog('party', 'Keepalive sync failed (active=$active)', e);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _onNetworkChanged = null;
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    }
  }
}

class NoopPartyKeepaliveBridge implements PartyKeepaliveBridge {
  @override
  void setCallbacks({VoidCallback? onNetworkChanged}) {}

  @override
  Future<void> syncState({required bool active}) async {}

  @override
  void dispose() {}
}
