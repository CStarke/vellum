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
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<void> Function() onExpire;
  final DateTime Function() _now;

  final StreamController<SleepTimerState> _controller =
      StreamController<SleepTimerState>.broadcast();
  SleepTimerState _state = const SleepTimerState.off();
  DateTime? _endsAt;
  Timer? _tickTimer;
  bool _disposed = false;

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
    _setState(
      SleepTimerState(
        mode: SleepTimerMode.endOfChapter,
        armedBookId: bookId,
        armedChapterIndex: chapterIndex,
      ),
    );
  }

  /// Triggers expiration if playback advances past the armed chapter naturally.
  void onNaturalChapterAdvance({
    required String? bookId,
    required int newChapterIndex,
  }) {
    if (_state.mode != SleepTimerMode.endOfChapter) return;
    if (bookId == _state.armedBookId &&
        newChapterIndex > (_state.armedChapterIndex ?? -1)) {
      _triggerExpire();
    }
  }

  void onBookCompleted() {
    if (_state.mode == SleepTimerMode.endOfChapter) {
      cancel();
    }
  }

  void cancel() {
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
    _tickTimer?.cancel();
    _tickTimer = null;
    await _controller.close();
  }
}
