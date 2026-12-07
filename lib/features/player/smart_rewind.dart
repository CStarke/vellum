/// Pure state machine deciding whether resuming playback should apply
/// smart rewind (fixed at 3 seconds) and what global position (in ms) to seek
/// back to.
class SmartRewindPolicy {
  SmartRewindPolicy({
    DateTime Function()? clock,
    this.minPauseDuration = const Duration(seconds: 4),
    this.rewindDuration = const Duration(seconds: 3),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration minPauseDuration;
  final Duration rewindDuration;

  DateTime? _pausedAt;
  bool _pendingSavedResume = false;

  /// Marks a restored or freshly opened saved position (> 0ms) as eligible
  /// for smart rewind on the next resume.
  void markColdRestore({required int globalPositionMs}) {
    if (globalPositionMs <= 0) {
      reset();
      return;
    }
    _pausedAt = null;
    _pendingSavedResume = true;
  }

  /// Records that playback paused at the current clock time.
  void markPaused() {
    _pausedAt = _clock();
    _pendingSavedResume = false;
  }

  /// Cancels any pending smart rewind because the user explicitly sought
  /// to a chosen position (scrub, chapter jump, bookmark, skip).
  void markExplicitSeek() {
    _pausedAt = null;
    _pendingSavedResume = false;
  }

  /// Clears all pending smart rewind state.
  void reset() {
    _pausedAt = null;
    _pendingSavedResume = false;
  }

  /// Consumes pending state and returns the rewound global position in ms if
  /// smart rewind should apply, or `null` otherwise.
  int? consumeResumeGlobalMs({required int currentGlobalMs}) {
    final pausedAt = _pausedAt;
    final pendingSaved = _pendingSavedResume;

    reset();

    if (rewindDuration <= Duration.zero || currentGlobalMs <= 0) {
      return null;
    }

    final pauseEligible =
        pausedAt != null && _clock().difference(pausedAt) >= minPauseDuration;

    if (!pendingSaved && !pauseEligible) {
      return null;
    }

    return (currentGlobalMs - rewindDuration.inMilliseconds).clamp(
      0,
      currentGlobalMs,
    );
  }
}
