import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/features/player/sleep_timer.dart';

void main() {
  test('SleepTimerController countdown ticks, extends, and expires cleanly',
      () async {
    var fakeNow = DateTime(2026, 12, 4, 1, 0, 0);
    var expiredCount = 0;
    final states = <SleepTimerState>[];

    final controller = SleepTimerController(
      now: () => fakeNow,
      onExpire: () async {
        expiredCount++;
      },
    );
    addTearDown(controller.dispose);
    final sub = controller.stream.listen(states.add);
    addTearDown(sub.cancel);

    controller.startCountdown(const Duration(seconds: 3));
    expect(controller.currentState.mode, SleepTimerMode.countdown);
    expect(controller.currentState.remaining, const Duration(seconds: 3));

    controller.extend(const Duration(seconds: 2));
    expect(controller.currentState.remaining, const Duration(seconds: 5));

    fakeNow = fakeNow.add(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 1100));

    expect(expiredCount, 1);
    expect(controller.currentState.isActive, isFalse);
  });

  test('SleepTimerController endOfChapter ignores manual seeks and fires on advance',
      () async {
    var expiredCount = 0;
    final controller = SleepTimerController(
      onExpire: () async {
        expiredCount++;
      },
    );
    addTearDown(controller.dispose);

    controller.startEndOfChapter(bookId: 'b1', chapterIndex: 2);
    expect(controller.currentState.mode, SleepTimerMode.endOfChapter);

    // Manual jump updates armed chapter without firing expire.
    controller.onManualNavigation(bookId: 'b1', chapterIndex: 4);
    expect(expiredCount, 0);
    expect(controller.currentState.armedChapterIndex, 4);

    // Same chapter or different book does not expire.
    controller.onNaturalChapterAdvance(bookId: 'b1', newChapterIndex: 4);
    controller.onNaturalChapterAdvance(bookId: 'other', newChapterIndex: 5);
    expect(expiredCount, 0);

    // Advancing naturally to chapter 5 triggers expiration and clears state.
    controller.onNaturalChapterAdvance(bookId: 'b1', newChapterIndex: 5);
    expect(expiredCount, 1);
    expect(controller.currentState.isActive, isFalse);
  });

  test('SleepTimerController cancel clears active timer without expiring', () async {
    var expiredCount = 0;
    final controller = SleepTimerController(
      onExpire: () async {
        expiredCount++;
      },
    );
    addTearDown(controller.dispose);

    controller.startCountdown(const Duration(minutes: 10));
    expect(controller.currentState.isActive, isTrue);

    controller.cancel();
    expect(controller.currentState.isActive, isFalse);
    expect(expiredCount, 0);
  });
}
