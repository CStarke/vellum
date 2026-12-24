import 'dart:async';

import '../../core/utils/debug_log.dart';

enum SleepTimerMode { off, countdown, endOfChapter }

class SleepTimerState {
  const SleepTimerState({
    required this.mode,
    this.remaining = Duration.zero,
    this.armedBookId,
    this.armedChapterIndex,
  });

  const SleepTimerState.off()
      : mode = SleepTimerMode.off,
        remaining = Duration.zero,
        armedBookId = null,
        armedChapterIndex = null;

  final SleepTimerMode mode;
  final Duration remaining;
  final String? armedBookId;
  final int? armedChapterIndex;

  bool get isActive => mode != SleepTimerMode.off;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SleepTimerState &&
        other.mode == mode &&
        other.remaining == remaining &&
        other.armedBookId == armedBookId &&
        other.armedChapterIndex == armedChapterIndex;
  }

  @override
  int get hashCode =>
      Object.hash(mode, remaining, armedBookId, armedChapterIndex);
}

class SleepTimerController {
  SleepTimerController({
    required this.onExpire,
    this.onChapterEnd,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<void> Function() onExpire;

  /// Used instead of [onExpire] when an end-of-chapter timer runs out, with
  /// the index of the chapter that comes next.
  final Future<void> Function(int nextChapterIndex)? onChapterEnd;
  final DateTime Function() _now;

  final StreamController<SleepTimerState> _controller =
      StreamController<SleepTimerState>.broadcast();
  SleepTimerState _state = const SleepTimerState.off();
  DateTime? _endsAt;
  Timer? _tickTimer;

  /// Pauses right before the armed chapter ends, so none of the next one is
  /// heard. Rescheduled on every position update while playing.
  Timer? _chapterStopTimer;
  bool _disposed = false;

  /// How early to stop, to allow for the pause itself taking a moment.
  static const chapterStopLead = Duration(milliseconds: 120);

  SleepTimerState get currentState => _state;
  Stream<SleepTimerState> get stream => _controller.stream;

  void startCountdown(Duration duration) {
    if (_disposed) return;
    if (duration <= Duration.zero) {
      cancel();
      return;
    }
    _tickTimer?.cancel();
    _endsAt = _now().add(duration);
    _setState(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        remaining: duration,
      ),
    );
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void extend(Duration delta) {
    if (_disposed || delta <= Duration.zero) return;
    if (_state.mode == SleepTimerMode.countdown && _endsAt != null) {
      _endsAt = _endsAt!.add(delta);
      final left = _endsAt!.difference(_now());
      _setState(
        SleepTimerState(
          mode: SleepTimerMode.countdown,
          remaining: left <= Duration.zero
              ? Duration.zero
              : Duration(seconds: (left.inMilliseconds / 1000).ceil()),
        ),
      );
      return;
    }
    startCountdown(delta);
  }

  void startEndOfChapter({
    required String? bookId,
    required int chapterIndex,
  }) {
    if (_disposed) return;
    _cancelChapterStop();
    _tickTimer?.cancel();
    _tickTimer = null;
    _endsAt = null;
    _setState(
      SleepTimerState(
        mode: SleepTimerMode.endOfChapter,
        armedBookId: bookId,
        armedChapterIndex: chapterIndex,
      ),
    );
  }

  /// Updates the armed chapter when the user seeks or switches chapters manually.
  void onManualNavigation({
    required String? bookId,
    required int chapterIndex,
  }) {
    if (_state.mode != SleepTimerMode.endOfChapter) return;
    _cancelChapterStop();
    _setState(
      SleepTimerState(
        mode: SleepTimerMode.endOfChapter,
        armedBookId: bookId,
        armedChapterIndex: chapterIndex,
      ),
    );
  }

  /// Called with each position update. [untilChapterEnd] is real time, so
  /// already divided by the playback speed.
  void onChapterProgress({
    required String? bookId,
    required int chapterIndex,
    required Duration untilChapterEnd,
    required bool playing,
  }) {
    if (_disposed ||
        !playing ||
        _state.mode != SleepTimerMode.endOfChapter ||
        bookId != _state.armedBookId ||
        chapterIndex != _state.armedChapterIndex ||
        untilChapterEnd > const Duration(seconds: 2)) {
      _cancelChapterStop();
      return;
    }
    _chapterStopTimer?.cancel();
    final wait = untilChapterEnd - chapterStopLead;
    _chapterStopTimer = Timer(
      wait.isNegative ? Duration.zero : wait,
      () => _expireAtChapter(chapterIndex + 1),
    );
  }

  /// Playback paused or stopped before the chapter ended.
  void onPlaybackHeld() => _cancelChapterStop();

  void _cancelChapterStop() {
    _chapterStopTimer?.cancel();
    _chapterStopTimer = null;
  }

  /// Triggers expiration if playback advances past the armed chapter naturally.
  void onNaturalChapterAdvance({
    required String? bookId,
    required int newChapterIndex,
  }) {
    if (_state.mode != SleepTimerMode.endOfChapter) return;
    if (bookId == _state.armedBookId &&
        newChapterIndex > (_state.armedChapterIndex ?? -1)) {
      _expireAtChapter(newChapterIndex);
    }
  }

  void onBookCompleted() {
    if (_state.mode == SleepTimerMode.endOfChapter) {
      cancel();
    }
  }

  void cancel() {
    _cancelChapterStop();
    _tickTimer?.cancel();
    _tickTimer = null;
    _endsAt = null;
    if (_state.mode != SleepTimerMode.off) {
      _setState(const SleepTimerState.off());
    }
  }

  void _onTick() {
    final endsAt = _endsAt;
    if (_state.mode != SleepTimerMode.countdown || endsAt == null) return;
    final remaining = endsAt.difference(_now());
    if (remaining <= Duration.zero) {
      _triggerExpire();
      return;
    }
    _setState(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        remaining: Duration(seconds: (remaining.inMilliseconds / 1000).ceil()),
      ),
    );
  }

  void _expireAtChapter(int nextChapterIndex) {
    final handler = onChapterEnd;
    if (handler == null) return _triggerExpire();
    cancel();
    unawaited(handler(nextChapterIndex).catchError((Object e, StackTrace _) {
      vlog('sleep', 'Sleep timer expiry action failed', e);
    }));
  }

  void _triggerExpire() {
    cancel();
    unawaited(onExpire().catchError((Object e, StackTrace _) {
      vlog('sleep', 'Sleep timer expiry action failed', e);
    }));
  }

  void _setState(SleepTimerState next) {
    _state = next;
    if (!_disposed && !_controller.isClosed) {
      _controller.add(next);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _cancelChapterStop();
    _tickTimer?.cancel();
    _tickTimer = null;
    await _controller.close();
  }
}
