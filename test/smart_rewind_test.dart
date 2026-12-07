import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/features/player/smart_rewind.dart';

void main() {
  group('SmartRewindPolicy', () {
    test('rewinds 3 seconds on cold restore when position > 0 and consumes once', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final policy = SmartRewindPolicy(clock: () => now);

      policy.markColdRestore(globalPositionMs: 15000);
      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 15000), 12000);
      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 12000), isNull);
    });

    test('clamps rewound position at 0 and skips 0ms restores', () {
      final policy = SmartRewindPolicy();

      policy.markColdRestore(globalPositionMs: 1200);
      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 1200), 0);

      policy.markColdRestore(globalPositionMs: 0);
      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 0), isNull);
    });

    test('ignores quick pause shorter than minimum threshold', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final policy = SmartRewindPolicy(clock: () => now);

      policy.markPaused();
      now = now.add(const Duration(seconds: 3, milliseconds: 999));

      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 30000), isNull);
    });

    test('rewinds 3 seconds after pause >= 4 seconds', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final policy = SmartRewindPolicy(clock: () => now);

      policy.markPaused();
      now = now.add(const Duration(seconds: 4));

      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 30000), 27000);
    });

    test('explicit seek cancels pending rewind until next pause', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final policy = SmartRewindPolicy(clock: () => now);

      policy.markPaused();
      now = now.add(const Duration(seconds: 10));
      policy.markExplicitSeek();

      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 60000), isNull);

      policy.markPaused();
      now = now.add(const Duration(seconds: 5));
      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 65000), 62000);
    });

    test('reset clears paused state', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final policy = SmartRewindPolicy(clock: () => now);

      policy.markPaused();
      now = now.add(const Duration(seconds: 20));
      policy.reset();

      expect(policy.consumeResumeGlobalMs(currentGlobalMs: 40000), isNull);
    });
  });
}
