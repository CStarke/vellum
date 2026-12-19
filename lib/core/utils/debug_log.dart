import 'dart:collection';

import 'package:flutter/foundation.dart';

/// One entry in the in-app [DebugLog].
class DebugLogEntry {
  const DebugLogEntry({
    required this.timestamp,
    required this.tag,
    required this.message,
    this.error,
    this.count = 1,
  });

  final DateTime timestamp;
  final String tag;
  final String message;
  final String? error;

  /// How many times in a row this exact entry was recorded.
  final int count;

  @override
  String toString() {
    final t = timestamp.toIso8601String().substring(11, 23); // HH:mm:ss.mmm
    final repeats = count > 1 ? ' (x$count)' : '';
    return error == null
        ? '$t [$tag] $message$repeats'
        : '$t [$tag] $message: $error$repeats';
  }
}

/// Small in-memory ring buffer of noteworthy events and swallowed errors
/// (relay connection, keepalive, scanning, playback), so problems seen on a
/// real device can be copied from Settings instead of disappearing silently.
///
/// Nothing is persisted or sent anywhere.
class DebugLog {
  DebugLog._();

  static final DebugLog instance = DebugLog._();
  static const int capacity = 500;

  final ListQueue<DebugLogEntry> _entries = ListQueue<DebugLogEntry>();

  List<DebugLogEntry> get entries => List.unmodifiable(_entries);

  void add(String tag, String message, [Object? error]) {
    final errorText = error?.toString();
    // Collapse back-to-back repeats so one recurring failure can't push
    // everything else out of the buffer.
    var count = 1;
    if (_entries.isNotEmpty) {
      final last = _entries.last;
      if (last.tag == tag &&
          last.message == message &&
          last.error == errorText) {
        count = last.count + 1;
        _entries.removeLast();
      }
    }
    final entry = DebugLogEntry(
      timestamp: DateTime.now(),
      tag: tag,
      message: message,
      error: errorText,
      count: count,
    );
    _entries.addLast(entry);
    while (_entries.length > capacity) {
      _entries.removeFirst();
    }
    if (kDebugMode) debugPrint('Vellum $entry');
  }

  /// Plain-text dump, newest last.
  String export() => _entries.map((e) => e.toString()).join('\n');

  @visibleForTesting
  void clear() => _entries.clear();
}

/// Records [message] (and optional [error]) under [tag] in [DebugLog].
void vlog(String tag, String message, [Object? error]) =>
    DebugLog.instance.add(tag, message, error);
