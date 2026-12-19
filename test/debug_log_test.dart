import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/core/utils/debug_log.dart';

void main() {
  setUp(DebugLog.instance.clear);

  test('records entries with tag, message and error, newest last', () {
    vlog('party', 'Joined room ABC123');
    vlog('scan', 'Could not list /x', const FormatException('denied'));
    final lines = DebugLog.instance.export().split('\n');
    expect(lines, hasLength(2));
    expect(lines[0], endsWith('[party] Joined room ABC123'));
    expect(lines[1], contains('[scan] Could not list /x: FormatException: denied'));
  });

  test('keeps only the most recent entries', () {
    for (var i = 0; i < DebugLog.capacity + 25; i++) {
      vlog('t', 'event $i');
    }
    final entries = DebugLog.instance.entries;
    expect(entries, hasLength(DebugLog.capacity));
    expect(entries.first.message, 'event 25');
    expect(entries.last.message, 'event ${DebugLog.capacity + 24}');
  });

  test('collapses back-to-back repeats into one counted entry', () {
    for (var i = 0; i < 3; i++) {
      vlog('player', 'Player stream error', 'boom');
    }
    vlog('player', 'Player stream error', 'different');
    final entries = DebugLog.instance.entries;
    expect(entries, hasLength(2));
    expect(entries.first.count, 3);
    expect(entries.first.toString(), endsWith('Player stream error: boom (x3)'));
  });
}
