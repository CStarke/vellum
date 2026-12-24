import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import '../../core/db/vellum_database.dart';
import '../../core/models/audiobook.dart';
import '../../core/utils/debug_log.dart';
import '../../core/utils/title_cleaner.dart';
import 'android_auto_library.dart';
import 'book_timeline.dart';
import 'sleep_timer.dart';
import 'smart_rewind.dart';

class ActivePlaybackSnapshot {
  const ActivePlaybackSnapshot({
    this.book,
    this.timeline,
    this.currentChapterIndex = 0,
    this.positionInChapterMs = 0,
    this.globalPositionMs = 0,
    this.isPlaying = false,
    this.isLoading = false,
    this.playbackSpeed = 1.0,
    this.errorMessage,
  });

  final BookWithDetails? book;
  final BookTimeline? timeline;
  final int currentChapterIndex;
  final int positionInChapterMs;
  final int globalPositionMs;
  final bool isPlaying;
  final bool isLoading;
  final double playbackSpeed;
  final String? errorMessage;

  Chapter? get currentChapter {
    final chapters = book?.chapters;
    if (chapters == null || chapters.isEmpty) return null;
    final idx = currentChapterIndex.clamp(0, chapters.length - 1);
    return chapters[idx];
  }

  int get totalDurationMs =>
      timeline?.totalDurationMs ?? book?.effectiveTotalDurationMs ?? 0;

  double get progressFraction {
    final total = totalDurationMs;
    if (total <= 0) return 0;
    return (globalPositionMs / total).clamp(0.0, 1.0);
  }
}

enum LocalControlKind {
  play,
  pause,
  skip,
  seek,
  speed,
  openBook,
}

class LocalPlaybackControlEvent {
  const LocalPlaybackControlEvent({
    required this.kind,
    required this.globalPositionMs,
    required this.isPlaying,
    required this.playbackSpeed,
    this.chapterIndex,
    this.positionInChapterMs,
    this.bookTitle,
    this.totalDurationMs,
    this.chapterTitle,
    this.deltaSeconds,
    this.fromInterruptionHold = false,
    this.isAutoResume = false,
  });

  final LocalControlKind kind;
  final int globalPositionMs;
  final bool isPlaying;
  final double playbackSpeed;
  final int? chapterIndex;
  final int? positionInChapterMs;
  final String? bookTitle;
  final int? totalDurationMs;
  final String? chapterTitle;
  final int? deltaSeconds;
  final bool fromInterruptionHold;
  final bool isAutoResume;
}

enum InterruptionAction {
  none,
  duck,
  unduck,
  pauseLocal,
  resumeLocal,
  pausePermanent,
}

/// Decides how an [AudioInterruptionEvent] should affect local playback.
///
/// Outside a Listening Party, Android notification chimes (`duck`) pause briefly
/// like standard spoken-audio players. Inside a Listening Party, notification
/// chimes lower volume temporarily instead of pausing so friends stay synced.
InterruptionAction resolveAudioInterruptionAction(
  AudioInterruptionEvent event, {
  required bool inListeningParty,
  required bool isPlaying,
  required bool isDucked,
  required bool pausedByInterruption,
}) {
  if (event.begin) {
    switch (event.type) {
      case AudioInterruptionType.duck:
        if (!isPlaying) return InterruptionAction.none;
        return inListeningParty
            ? InterruptionAction.duck
            : InterruptionAction.pauseLocal;
      case AudioInterruptionType.pause:
        return isPlaying
            ? InterruptionAction.pauseLocal
            : InterruptionAction.none;
      case AudioInterruptionType.unknown:
        return (isPlaying || pausedByInterruption)
            ? InterruptionAction.pausePermanent
            : InterruptionAction.none;
    }
  }
  switch (event.type) {
    case AudioInterruptionType.duck:
      if (isDucked) return InterruptionAction.unduck;
      if (pausedByInterruption) return InterruptionAction.resumeLocal;
      return InterruptionAction.none;
    case AudioInterruptionType.pause:
      if (pausedByInterruption) return InterruptionAction.resumeLocal;
      return InterruptionAction.none;
    case AudioInterruptionType.unknown:
      return InterruptionAction.none;
  }
}

class VellumAudioHandler extends BaseAudioHandler {
  VellumAudioHandler._(
    this._db, {
    this.onEnsureReadPermission,
    this.audioServiceActive = false,
  }) {
    _bindStreams();
  }

  static const int _persistIntervalMs = 3500;
  static const double _duckVolume = 0.25;
  static const int _notificationColorArgb = 0xFFD49B54;
  static const Map<String, dynamic> _androidBrowsableRootExtras =
      <String, dynamic>{
    'android.media.browse.SEARCH_SUPPORTED': true,
    AndroidContentStyle.supportedKey: true,
    AndroidContentStyle.browsableHintKey:
        AndroidContentStyle.categoryListItemHintValue,
    AndroidContentStyle.playableHintKey:
        AndroidContentStyle.listItemHintValue,
  };

  final VellumDatabase _db;
  final Future<bool> Function(String filePath)? onEnsureReadPermission;
  final bool audioServiceActive;
  final AudioPlayer _player = AudioPlayer(handleInterruptions: false);

  final StreamController<ActivePlaybackSnapshot> _snapshotController =
      StreamController<ActivePlaybackSnapshot>.broadcast();
  final StreamController<LocalPlaybackControlEvent> _localControlController =
      StreamController<LocalPlaybackControlEvent>.broadcast();
  ActivePlaybackSnapshot _snapshot = const ActivePlaybackSnapshot();

  ActivePlaybackSnapshot get currentSnapshot => _snapshot;
  bool get isHeldByInterruption => _heldByInterruption;
  Stream<ActivePlaybackSnapshot> get snapshotStream =>
      _snapshotController.stream;
  Stream<LocalPlaybackControlEvent> get localControlEvents =>
      _localControlController.stream;

  /// Non-zero while a command caused by the Listening Party (not the user)
  /// is executing. Commands run one at a time through [_enqueue], so raising
  /// this *inside* the queued command suppresses exactly that command's
  /// control events — never a user's pause/seek queued around it.
  int _remoteSyncDepth = 0;

  Future<void> _runAsRemoteLocked(Future<void> Function() body) async {
    _remoteSyncDepth++;
    try {
      await body();
    } finally {
      _remoteSyncDepth--;
    }
  }

  void _emitLocalControl(
    LocalControlKind kind, {
    int? deltaSeconds,
    bool? isPlayingOverride,
    bool fromInterruptionHold = false,
    bool isAutoResume = false,
  }) {
    if (_disposed || _remoteSyncDepth > 0 || _localControlController.isClosed) {
      return;
    }
    final snap = _snapshot;
    _localControlController.add(
      LocalPlaybackControlEvent(
        kind: kind,
        globalPositionMs: snap.globalPositionMs,
        isPlaying: isPlayingOverride ?? snap.isPlaying,
        playbackSpeed: snap.playbackSpeed,
        chapterIndex: snap.currentChapterIndex,
        positionInChapterMs: snap.positionInChapterMs,
        bookTitle: snap.book?.book.displayTitle,
        totalDurationMs: snap.totalDurationMs,
        chapterTitle: snap.currentChapter?.title,
        deltaSeconds: deltaSeconds,
        fromInterruptionHold: fromInterruptionHold,
        isAutoResume: isAutoResume,
      ),
    );
  }

  void _setSnapshot(ActivePlaybackSnapshot next) {
    _snapshot = next;
    if (!_snapshotController.isClosed) {
      _snapshotController.add(next);
    }
  }

  BookWithDetails? _currentBook;
  BookTimeline? _timeline;
  AppSettings _settings = const AppSettings();
  int _lastPersistedAtMs = 0;
  int _lastChapterIdx = 0;
  double _currentSpeed = 1.0;
  bool _sourceReady = false;
  bool _wasPlaying = false;
  bool _disposed = false;
  bool _inListeningParty = false;
  bool _stopForegroundOnPause = true;
  bool _hasMediaForeground = false;
  bool _duckedForInterruption = false;
  bool _pausedByInterruption = false;
  bool _heldByInterruption = false;
  Timer? _duckSafetyTimer;
  Future<void> _commandQueue = Future.value();

  final SmartRewindPolicy _smartRewind = SmartRewindPolicy();
  final AndroidAutoLibrary _androidAuto = AndroidAutoLibrary();
  final Map<String, Sink<Map<String, dynamic>>> _childrenSinks = {};
  String? _publishedQueueSignature;
  SleepTimerController? _sleepTimerController;
  SleepTimerController get _sleepTimer => _sleepTimerController ??=
      SleepTimerController(
        onExpire: _onSleepTimerExpired,
        onChapterEnd: _onSleepTimerChapterEnd,
      );

  SleepTimerState get currentSleepTimer => _sleepTimer.currentState;
  Stream<SleepTimerState> get sleepTimerStream => _sleepTimer.stream;

  void setSleepTimer(Duration duration) => _sleepTimer.startCountdown(duration);

  void extendSleepTimer(Duration delta) => _sleepTimer.extend(delta);

  void setSleepTimerEndOfChapter() => _sleepTimer.startEndOfChapter(
        bookId: _currentBook?.book.id,
        chapterIndex: _snapshot.currentChapterIndex,
      );

  void cancelSleepTimer() => _sleepTimer.cancel();

  /// Pauses, then waits at the very start of the next chapter, so pressing
  /// play begins it cleanly instead of replaying the end of the last one.
  Future<void> _onSleepTimerChapterEnd(int nextChapterIndex) async {
    if (!_player.playing) return;
    // In a party, the room decides where everyone is when you come back.
    if (_inListeningParty) return _onSleepTimerExpired();
    final bookId = _currentBook?.book.id;
    await pause();
    await _enqueue(() async {
      final timeline = _timeline;
      if (_disposed ||
          _player.playing ||
          timeline == null ||
          _currentBook?.book.id != bookId ||
          nextChapterIndex >= timeline.chapters.length) {
        return;
      }
      _smartRewind.markExplicitSeek();
      await _seekToTargetLocked(timeline.fromChapter(nextChapterIndex));
    });
  }

  Future<void> _onSleepTimerExpired() async {
    if (!_player.playing) return;
    if (_inListeningParty) {
      // Your sleep timer only pauses you. Like a phone call, this is a local
      // hold: the party keeps playing, room updates are ignored while held,
      // and pressing play catches you up to wherever the party is.
      await _enqueue(
        () => _pauseForInterruptionLocked(rememberForResume: false),
      );
      return;
    }
    await pause();
  }

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<PlayerException>? _errorSub;
  StreamSubscription<int?>? _idxSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<AppSettings>? _settingsSub;
  StreamSubscription<Set<String>?>? _booksSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _noisySub;

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _commandQueue
        .catchError((Object _, StackTrace _) {})
        .then((_) async {
      if (!_disposed) {
        try {
          await action();
        } catch (e) {
          // Most callers fire-and-forget; record failures here once so they
          // never vanish, then rethrow for callers that do await.
          vlog('player', 'Playback command failed', e);
          rethrow;
        }
      }
    });
    _commandQueue = next;
    return next;
  }

  /// Queues [action] without waiting for it. [_enqueue] logs any failure, so
  /// the error is only dropped here because there is nobody to receive it.
  void _enqueueDetached(Future<void> Function() action) =>
      unawaited(_enqueue(action).catchError((Object _, StackTrace _) {}));

  // One player error reaches every derived stream; identical messages collapse
  // into a single debug log entry.
  void _logStreamError(Object e, StackTrace _) =>
      vlog('player', 'Player stream error', e);

  /// The player reported an error outside of loading, e.g. the next chapter's
  /// file is missing. Without handling, the app would look like it's still
  /// playing while silent.
  Future<void> _onPlayerError(PlayerException error) async {
    vlog('player', 'Playback error', error);
    // Load failures are reported by _prepareSourceLocked.
    if (_disposed || !_sourceReady) return;
    final bookId = _currentBook?.book.id;
    // Some decoders report recoverable glitches as errors and keep playing, so
    // let the player settle, then only step in if it is no longer advancing.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (_disposed) return;
    final settledPosition = _player.position;
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    if (_disposed) return;
    _enqueueDetached(() async {
      if (!_sourceReady ||
          _currentBook?.book.id != bookId ||
          _player.processingState != ProcessingState.idle ||
          _player.position != settledPosition) {
        return;
      }
      // Unprepared, so pressing play reloads the file from the current spot.
      _sourceReady = false;
      _wasPlaying = false;
      _smartRewind.markPaused();
      await _player.pause();
      final snap = _snapshot;
      _setSnapshot(
        ActivePlaybackSnapshot(
          book: _currentBook,
          timeline: _timeline,
          currentChapterIndex: snap.currentChapterIndex,
          positionInChapterMs: snap.positionInChapterMs,
          globalPositionMs: snap.globalPositionMs,
          isPlaying: false,
          isLoading: false,
          playbackSpeed: _currentSpeed,
          errorMessage: 'Playback stopped: the audio file could not be read. '
              'Check that it is still available, then press play to retry.',
        ),
      );
      _publishAudioServiceState();
    });
  }

  static Future<VellumAudioHandler> create(
    VellumDatabase db, {
    Future<bool> Function(String filePath)? onEnsureReadPermission,
  }) async {
    if (Platform.isWindows || Platform.isLinux) {
      JustAudioMediaKit.title = 'Vellum';
      JustAudioMediaKit.ensureInitialized(
        windows: true,
        linux: true,
      );
    }

    late final VellumAudioHandler handler;
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      final session = await AudioSession.instance;
      await session.configure(
        const AudioSessionConfiguration.speech().copyWith(
          androidWillPauseWhenDucked: false,
        ),
      );
      handler = await AudioService.init<VellumAudioHandler>(
        builder: () => VellumAudioHandler._(
          db,
          onEnsureReadPermission: onEnsureReadPermission,
          audioServiceActive: true,
        ),
        config: _serviceConfig(stopForegroundOnPause: true),
      );
    } else {
      handler = VellumAudioHandler._(
        db,
        onEnsureReadPermission: onEnsureReadPermission,
      );
    }

    await handler._initializeFromDb();
    return handler;
  }

  Future<void> _initializeFromDb() => _enqueue(() async {
        _settings = await _db.getSettings();
        final last = await _db.getMostRecentlyPlayedBook();
        if (last != null && last.chapters.isNotEmpty) {
          _showSavedSpotLocked(last);
        } else {
          _publishAudioServiceState();
        }
      });

  /// Shows [details] paused at its saved position without loading audio; the
  /// next play() loads it from there.
  void _showSavedSpotLocked(BookWithDetails details) {
    _currentBook = details;
    _timeline = BookTimeline(details.chapters);
    final target =
        _timeline!.fromGlobalMs(details.playbackState?.globalPositionMs ?? 0);
    _lastChapterIdx = target.chapterIndex;
    _currentSpeed = normalizePlaybackSpeed(
      details.playbackState?.playbackSpeed ?? 1.0,
    );
    _sourceReady = false;
    _wasPlaying = false;
    _smartRewind.markColdRestore(globalPositionMs: target.globalPositionMs);
    _syncOutputs(explicitTarget: target, isLoading: false, clearError: true);
  }

  /// Pauses, then runs [apply] with no other playback command able to save a
  /// position in between. [apply] imports a backup and returns the IDs of books
  /// whose position it changed, so the open book can move to its new spot
  /// instead of later overwriting it with the old one.
  Future<void> runLibraryRestore(Future<Set<String>> Function() apply) =>
      _enqueue(() async {
        if (_player.playing || _wasPlaying) {
          _wasPlaying = false;
          _smartRewind.markPaused();
          await _player.pause();
        }
        _pausedByInterruption = false;
        await _persistCurrentSpotLocked(force: true);
        _syncOutputs(publishMediaItem: false);

        final movedIds = await apply();

        final activeId = _currentBook?.book.id;
        if (activeId != null && !movedIds.contains(activeId)) return;
        final details = activeId == null
            ? await _db.getMostRecentlyPlayedBook()
            : await _db.getBookWithDetails(activeId);
        if (_disposed || details == null || details.chapters.isEmpty) return;
        _sleepTimer.cancel();
        _showSavedSpotLocked(details);
      });

  void _bindStreams() {
    _settingsSub = _db.settingsChanges.listen(
      (updated) {
        if (_disposed) return;
        _settings = updated;
        _publishAudioServiceState();
      },
      onError: _logStreamError,
    );
    _booksSub = _db.bookChanges.listen(
      (changedBookIds) {
        if (_disposed) return;
        for (final sink in _childrenSinks.values) {
          sink.add(const <String, dynamic>{});
        }
        final activeId = _currentBook?.book.id;
        if (activeId == null) return;
        if (changedBookIds == null || changedBookIds.contains(activeId)) {
          _enqueueDetached(() => _syncActiveBookFromDbLocked(activeId));
        }
      },
      onError: _logStreamError,
    );
    _posSub = _player.positionStream.listen(
      _onPositionTick,
      onError: _logStreamError,
    );
    _stateSub = _player.playerStateStream.listen(
      (playerState) {
        if (!_sourceReady || _disposed) return;
        if (!playerState.playing) _sleepTimer.onPlaybackHeld();
        if (playerState.processingState == ProcessingState.completed) {
          _wasPlaying = false;
          _smartRewind.reset();
          _enqueueDetached(_handleBookCompletedLocked);
        } else if (playerState.playing) {
          _wasPlaying = true;
        } else if (_wasPlaying) {
          _wasPlaying = false;
          _smartRewind.markPaused();
          _enqueueDetached(() => _persistCurrentSpotLocked(force: true));
        }
        _syncOutputs(publishMediaItem: false);
      },
      onError: _logStreamError,
    );
    _errorSub = _player.errorStream.listen(
      _onPlayerError,
      onError: _logStreamError,
    );
    _idxSub = _player.currentIndexStream.listen(
      _handleChapterIndexChanged,
      onError: _logStreamError,
    );
    _durSub = _player.durationStream.listen(
      (dur) {
        if (!_sourceReady || _disposed || dur == null || dur.inMilliseconds <= 0) {
          return;
        }
        _enqueueDetached(() => _maybeSyncMeasuredDurationLocked(dur.inMilliseconds));
      },
      onError: _logStreamError,
    );
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      unawaited(_bindAudioSessionStreams());
    }
  }

  Future<void> _bindAudioSessionStreams() async {
    try {
      final session = await AudioSession.instance;
      if (_disposed) return;
      _noisySub = session.becomingNoisyEventStream.listen((_) {
        _enqueueDetached(() => _pauseForInterruptionLocked(rememberForResume: false));
      });
      _interruptionSub = session.interruptionEventStream.listen((event) {
        _enqueueDetached(() => _handleAudioInterruptionLocked(event));
      });
    } catch (e) {
      // Without these, unplugging headphones or a phone call won't pause.
      vlog('audio', 'Could not listen for audio interruptions', e);
    }
  }

  void _setHasMediaForeground(bool next) {
    _hasMediaForeground = next;
  }

  /// The single source of truth for the media notification / service config,
  /// used both at startup and when a Listening Party toggles whether the
  /// notification stays in the foreground while paused.
  static AudioServiceConfig _serviceConfig({
    required bool stopForegroundOnPause,
  }) {
    return AudioServiceConfig(
      androidNotificationChannelId: 'dev.vellum.vellum.playback',
      androidNotificationChannelName: 'Vellum Playback',
      androidNotificationIcon: 'drawable/ic_notification',
      notificationColor: const Color(_notificationColorArgb),
      // audio_service requires ongoing == stopForegroundOnPause when ongoing.
      androidNotificationOngoing: stopForegroundOnPause,
      androidStopForegroundOnPause: stopForegroundOnPause,
      androidBrowsableRootExtras: _androidBrowsableRootExtras,
    );
  }

  /// Mirrors audio_service's private `AudioServiceConfig._toMessage()`, so a
  /// reconfigure sends exactly what [_serviceConfig] describes.
  static AudioServiceConfigMessage _configMessage(AudioServiceConfig c) {
    return AudioServiceConfigMessage(
      androidResumeOnClick: c.androidResumeOnClick,
      androidNotificationChannelId: c.androidNotificationChannelId,
      androidNotificationChannelName: c.androidNotificationChannelName,
      androidNotificationChannelDescription:
          c.androidNotificationChannelDescription,
      notificationColor: c.notificationColor,
      androidNotificationIcon: c.androidNotificationIcon,
      androidShowNotificationBadge: c.androidShowNotificationBadge,
      androidNotificationClickStartsActivity:
          c.androidNotificationClickStartsActivity,
      androidNotificationOngoing: c.androidNotificationOngoing,
      androidStopForegroundOnPause: c.androidStopForegroundOnPause,
      artDownscaleWidth: c.artDownscaleWidth,
      artDownscaleHeight: c.artDownscaleHeight,
      fastForwardInterval: c.fastForwardInterval,
      rewindInterval: c.rewindInterval,
      preloadArtwork: c.preloadArtwork,
      androidBrowsableRootExtras: c.androidBrowsableRootExtras,
    );
  }

  Future<void> _configureAndroidForegroundOnPause({
    required bool stopForegroundOnPause,
  }) async {
    if (_disposed || _stopForegroundOnPause == stopForegroundOnPause) return;
    _stopForegroundOnPause = stopForegroundOnPause;
    if (audioServiceActive && Platform.isAndroid) {
      try {
        await AudioServicePlatform.instance.configure(
          ConfigureRequest(
            config: _configMessage(
              _serviceConfig(stopForegroundOnPause: stopForegroundOnPause),
            ),
          ),
        );
      } catch (e) {
        vlog('audio', 'Reconfiguring media notification failed', e);
      }
    }
    if (stopForegroundOnPause && !_player.playing && _hasMediaForeground) {
      _setHasMediaForeground(false);
      if (audioServiceActive) {
        playbackState.add(
          playbackState.value.copyWith(
            processingState: AudioProcessingState.idle,
            playing: false,
          ),
        );
      }
    }
  }

  Future<void> setPartyPausedIdleSleep(bool sleep) async {
    if (_disposed || !_inListeningParty) return;
    await _configureAndroidForegroundOnPause(stopForegroundOnPause: sleep);
  }

  Future<void> setListeningPartyActive(bool active) async {
    _inListeningParty = active;
    if (!active) {
      _heldByInterruption = false;
    }
    await _configureAndroidForegroundOnPause(stopForegroundOnPause: !active);
    if (active || !_duckedForInterruption) {
      return;
    }
    await _enqueue(_restoreDuckVolumeLocked);
  }

  Future<void> _handleAudioInterruptionLocked(AudioInterruptionEvent event) async {
    if (_disposed) return;
    final action = resolveAudioInterruptionAction(
      event,
      inListeningParty: _inListeningParty,
      isPlaying: _player.playing,
      isDucked: _duckedForInterruption,
      pausedByInterruption: _pausedByInterruption,
    );
    switch (action) {
      case InterruptionAction.none:
        return;
      case InterruptionAction.duck:
        _duckedForInterruption = true;
        _duckSafetyTimer?.cancel();
        _duckSafetyTimer = Timer(const Duration(seconds: 10), () {
          if (!_disposed && _duckedForInterruption) {
            _enqueueDetached(_restoreDuckVolumeLocked);
          }
        });
        await _player.setVolume(_duckVolume);
      case InterruptionAction.unduck:
        await _restoreDuckVolumeLocked();
      case InterruptionAction.pauseLocal:
        await _pauseForInterruptionLocked(rememberForResume: true);
      case InterruptionAction.pausePermanent:
        await _pauseForInterruptionLocked(rememberForResume: false);
      case InterruptionAction.resumeLocal:
        _pausedByInterruption = false;
        if (!_player.playing && _sourceReady) {
          final wasHeld = _heldByInterruption;
          _heldByInterruption = false;
          await _startPlayingLocked(emitControl: false);
          if (_inListeningParty && wasHeld) {
            _emitLocalControl(
              LocalControlKind.play,
              isPlayingOverride: true,
              fromInterruptionHold: true,
              isAutoResume: true,
            );
          }
        } else {
          _heldByInterruption = false;
        }
    }
  }

  Future<void> _restoreDuckVolumeLocked() async {
    _duckSafetyTimer?.cancel();
    _duckSafetyTimer = null;
    if (!_duckedForInterruption) return;
    _duckedForInterruption = false;
    await _player.setVolume(1.0);
  }

  Future<void> _pauseForInterruptionLocked({
    required bool rememberForResume,
  }) async {
    if (_disposed) return;
    final wasPlaying = _player.playing || _wasPlaying;
    _pausedByInterruption = rememberForResume && wasPlaying;
    _wasPlaying = false;
    if (!wasPlaying) return;
    if (_inListeningParty) {
      _heldByInterruption = true;
    }
    _smartRewind.markPaused();
    await _player.pause();
    await _persistCurrentSpotLocked(force: true);
    _syncOutputs(publishMediaItem: false);
  }

  Future<void> _syncActiveBookFromDbLocked(String bookId) async {
    final current = _currentBook;
    if (_disposed || current == null || current.book.id != bookId) return;

    final refreshed = await _db.getBookWithDetails(bookId);
    if (_disposed || _currentBook?.book.id != bookId) return;

    if (refreshed == null) {
      await _clearActiveBookLocked();
      return;
    }

    final metadataOrChaptersChanged =
        !_sameBookCatalog(current, refreshed);
    _currentBook = refreshed;
    if (metadataOrChaptersChanged) {
      _timeline = BookTimeline(refreshed.chapters);
      _syncOutputs();
    }
  }

  bool _sameBookCatalog(BookWithDetails a, BookWithDetails b) {
    if (a.book != b.book ||
        a.chapters.length != b.chapters.length ||
        a.bookmarks.length != b.bookmarks.length) {
      return false;
    }
    for (var i = 0; i < a.chapters.length; i++) {
      if (a.chapters[i].durationMs != b.chapters[i].durationMs ||
          a.chapters[i].title != b.chapters[i].title) {
        return false;
      }
    }
    return true;
  }

  Future<void> _clearActiveBookLocked() async {
    _sourceReady = false;
    _wasPlaying = false;
    _lastChapterIdx = 0;
    _currentSpeed = 1.0;
    _smartRewind.reset();
    _sleepTimer.cancel();
    await _player.stop();
    _currentBook = null;
    _timeline = null;
    _publishedQueueSignature = null;
    mediaItem.add(null);
    queueTitle.add('');
    queue.add(const []);
    _setSnapshot(const ActivePlaybackSnapshot());
    _publishAudioServiceState();
  }

  /// Opens [details]. Pass [fromRemoteSync] when the Listening Party (not the
  /// user) is switching books, so the switch isn't broadcast back to the room.
  Future<void> openBook(
    BookWithDetails details, {
    bool autoPlay = true,
    int? overrideGlobalMs,
    bool fromRemoteSync = false,
  }) =>
      _enqueue(() {
        Future<void> open() => _openBookLocked(
              details,
              autoPlay: autoPlay,
              overrideGlobalMs: overrideGlobalMs,
            );
        return fromRemoteSync ? _runAsRemoteLocked(open) : open();
      });

  Future<void> _openBookLocked(
    BookWithDetails details, {
    required bool autoPlay,
    int? overrideGlobalMs,
  }) async {
    if (_disposed || details.chapters.isEmpty) return;

    // Persist previous active book before switching.
    if (_sourceReady) {
      await _persistCurrentSpotLocked(force: true);
      if (_disposed) return;
    }

    final nextTimeline = BookTimeline(details.chapters);
    _currentSpeed = normalizePlaybackSpeed(
      details.playbackState?.playbackSpeed ?? 1.0,
    );
    final initialGlobal =
        overrideGlobalMs ?? details.playbackState?.globalPositionMs ?? 0;
    final initialTarget = nextTimeline.fromGlobalMs(initialGlobal);

    if (overrideGlobalMs != null) {
      _smartRewind.markExplicitSeek();
    } else {
      _smartRewind.markColdRestore(
        globalPositionMs: initialTarget.globalPositionMs,
      );
    }

    final effectiveGlobalMs = autoPlay
        ? (_smartRewind.consumeResumeGlobalMs(
              currentGlobalMs: initialTarget.globalPositionMs,
            ) ??
            initialTarget.globalPositionMs)
        : initialTarget.globalPositionMs;
    final target = nextTimeline.fromGlobalMs(effectiveGlobalMs);

    final prepared = await _prepareSourceLocked(details, nextTimeline, target);
    if (!prepared || _disposed) return;

    if (autoPlay) {
      await _startPlayingLocked(emitControl: false);
    } else if (overrideGlobalMs != null || details.playbackState == null) {
      await _persistCurrentSpotLocked(force: true, explicitTarget: target);
    }
    _emitLocalControl(LocalControlKind.openBook);
  }

  /// Prepares [_player] with [details] positioned at [target] without touching
  /// smart-rewind policy. Returns `true` when ready.
  Future<bool> _prepareSourceLocked(
    BookWithDetails details,
    BookTimeline timeline,
    TimelineTarget target,
  ) async {
    _sourceReady = false;
    _wasPlaying = false;
    if (_player.playing) {
      await _player.pause();
      if (_disposed) return false;
    }

    _currentBook = details;
    _timeline = timeline;
    _lastChapterIdx = target.chapterIndex;

    if (_sleepTimer.currentState.mode == SleepTimerMode.endOfChapter &&
        _sleepTimer.currentState.armedBookId != details.book.id) {
      _sleepTimer.cancel();
    } else {
      _sleepTimer.onManualNavigation(
        bookId: details.book.id,
        chapterIndex: target.chapterIndex,
      );
    }

    _syncOutputs(explicitTarget: target, isLoading: true, publishMediaItem: false);

    try {
      final permissionHook = onEnsureReadPermission;
      if (permissionHook != null && Platform.isAndroid) {
        final permitted = await permissionHook(details.chapters.first.filePath);
        if (_disposed) return false;
        if (!permitted) {
          throw const FileSystemException(
            'Storage permission denied. Allow Audio or All files access in Settings.',
          );
        }
      }

      if (timeline.isSingleFile) {
        await _player.setFilePath(
          details.chapters.first.filePath,
          initialPosition: Duration(milliseconds: target.fileSeekPositionMs),
        );
      } else {
        final sources = [
          for (final ch in details.chapters)
            AudioSource.file(
              ch.filePath,
              tag: _mediaItemForChapter(details.book, ch),
            ),
        ];
        await _player.setAudioSources(
          sources,
          initialIndex: target.chapterIndex,
          initialPosition: Duration(milliseconds: target.fileSeekPositionMs),
        );
      }
      if (_disposed) return false;

      await _player.setSpeed(_currentSpeed);
      if (_disposed) return false;

      _sourceReady = true;
      _syncOutputs(explicitTarget: target, isLoading: false, clearError: true);
      return true;
    } catch (e) {
      if (_disposed) return false;
      _sourceReady = false;
      vlog('player', 'Could not open "${details.book.displayTitle}"', e);
      final rawErr = e.toString();
      final isPermError =
          rawErr.contains('EACCES') || rawErr.contains('Permission denied');
      _setSnapshot(
        ActivePlaybackSnapshot(
          book: _currentBook,
          timeline: _timeline,
          currentChapterIndex: target.chapterIndex,
          positionInChapterMs: target.positionInChapterMs,
          globalPositionMs: target.globalPositionMs,
          isPlaying: false,
          isLoading: false,
          playbackSpeed: _currentSpeed,
          errorMessage: isPermError
              ? 'Permission denied reading audio file. Allow Audio access in Settings and retry.'
              : 'Unable to open audio file: $e',
        ),
      );
      _publishAudioServiceState();
      return false;
    }
  }

  Future<bool> _ensureSourceReadyLocked() async {
    if (_sourceReady) return true;
    final book = _currentBook;
    final timeline = _timeline;
    if (book == null || timeline == null || book.chapters.isEmpty) {
      return false;
    }
    final target = timeline.fromGlobalMs(_snapshot.globalPositionMs);
    return _prepareSourceLocked(book, timeline, target);
  }

  @override
  Future<void> play() => _enqueue(_playLocked);

  Future<void> _playLocked() async {
    if (_disposed) return;

    if (!_sourceReady) {
      final book = _currentBook;
      final timeline = _timeline;
      if (book == null || timeline == null || book.chapters.isEmpty) return;
      final rewoundMs = _smartRewind.consumeResumeGlobalMs(
        currentGlobalMs: _snapshot.globalPositionMs,
      );
      final target = timeline.fromGlobalMs(rewoundMs ?? _snapshot.globalPositionMs);
      final prepared = await _prepareSourceLocked(book, timeline, target);
      if (!prepared || _disposed) return;
    } else if (_player.processingState == ProcessingState.completed) {
      final timeline = _timeline;
      if (timeline != null && timeline.chapters.isNotEmpty) {
        _smartRewind.reset();
        await _seekToTargetLocked(timeline.fromChapter(0));
      }
    } else if (!_player.playing) {
      final timeline = _timeline;
      final rewoundMs = _smartRewind.consumeResumeGlobalMs(
        currentGlobalMs: _snapshot.globalPositionMs,
      );
      if (rewoundMs != null &&
          rewoundMs != _snapshot.globalPositionMs &&
          timeline != null) {
        await _seekToTargetLocked(
          timeline.fromGlobalMs(rewoundMs),
          updateSleepTimer: false,
        );
      }
    }

    await _startPlayingLocked();
  }

  Future<void> _startPlayingLocked({bool emitControl = true}) async {
    final wasHeld = _heldByInterruption;
    _pausedByInterruption = false;
    _heldByInterruption = false;
    // just_audio's play() Future stays pending until pause/stop/completion;
    // awaiting it here would deadlock _commandQueue against pause/skip/seek.
    unawaited(
      _player.play().catchError((Object e, StackTrace _) {
        vlog('player', 'play() failed', e);
      }),
    );
    _syncOutputs(clearError: true);
    if (emitControl) {
      _emitLocalControl(
        LocalControlKind.play,
        isPlayingOverride: true,
        fromInterruptionHold: wasHeld,
      );
    }
    await _persistCurrentSpotLocked(force: true);
  }

  @override
  Future<void> pause() => _enqueue(() async {
        if (_disposed) return;
        _pausedByInterruption = false;
        _heldByInterruption = false;
        await _restoreDuckVolumeLocked();
        final wasPlaying = _player.playing || _wasPlaying;
        _wasPlaying = false;
        if (wasPlaying) {
          _smartRewind.markPaused();
        }
        await _player.pause();
        await _persistCurrentSpotLocked(force: true);
        _syncOutputs(publishMediaItem: false);
        _emitLocalControl(LocalControlKind.pause, isPlayingOverride: false);
      });

  @override
  Future<void> stop() => _enqueue(_stopLocked);

  Future<void> _stopLocked() async {
    if (_disposed) return;
    _pausedByInterruption = false;
    _heldByInterruption = false;
    await _restoreDuckVolumeLocked();
    _wasPlaying = false;
    _smartRewind.reset();
    // Persist the current position while source state is still active.
    if (_sourceReady) {
      await _persistCurrentSpotLocked(force: true);
    }
    _sourceReady = false;
    await _player.stop();
    await super.stop();
    _syncOutputs(publishMediaItem: false);
  }

  Future<void> Function()? _beforeTaskRemoved;

  /// Registers work to run (bounded) when the user swipes Vellum away from
  /// Recents, before playback stops — e.g. leaving a Listening Party so other
  /// members see it immediately.
  void setBeforeTaskRemoved(Future<void> Function()? callback) {
    _beforeTaskRemoved = callback;
  }

  @override
  Future<void> onTaskRemoved() async {
    final before = _beforeTaskRemoved;
    if (before != null) {
      try {
        await before().timeout(const Duration(milliseconds: 1500));
      } catch (e) {
        vlog('player', 'Task-removed hook failed', e);
      }
    }
    await stop();
    await super.onTaskRemoved();
  }

  @override
  Future<void> rewind() => skipBy(-_settings.skipBackSeconds);

  @override
  Future<void> fastForward() => skipBy(_settings.skipForwardSeconds);

  @override
  Future<void> skipToPrevious() => jumpToPreviousChapter();

  @override
  Future<void> skipToNext() => jumpToNextChapter();

  @override
  Future<void> click([MediaButton button = MediaButton.media]) {
    switch (button) {
      case MediaButton.next:
        return fastForward();
      case MediaButton.previous:
        return rewind();
      case MediaButton.media:
        return super.click(button);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) => jumpToChapter(index, autoPlay: true);

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    if (_disposed) return const [];
    if (parentMediaId == AndroidAutoLibrary.rootId) {
      return _androidAuto.getChildren(const [], parentMediaId);
    }
    final books = await _db.getAllBooksWithDetails();
    return _androidAuto.getChildren(books, parentMediaId);
  }

  @override
  subscribeToChildren(String parentMediaId) {
    final stream = super.subscribeToChildren(parentMediaId);
    _childrenSinks[parentMediaId] ??= stream as Sink<Map<String, dynamic>>;
    return stream;
  }

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    if (_disposed) return null;
    final books = await _db.getAllBooksWithDetails();
    return _androidAuto.getMediaItem(books, mediaId);
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    if (_disposed) return const [];
    final books = await _db.getAllBooksWithDetails();
    return _androidAuto.search(books, query);
  }

  @override
  Future<void> prepareFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) =>
      _openFromMediaId(mediaId, autoPlay: false);

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) =>
      _openFromMediaId(mediaId, autoPlay: true);

  @override
  Future<void> prepareFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) =>
      _openFromSearch(query, autoPlay: false);

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) =>
      _openFromSearch(query, autoPlay: true);

  Future<void> _openFromMediaId(
    String mediaId, {
    required bool autoPlay,
  }) async {
    if (_disposed) return;
    final bookId = AndroidAutoLibrary.parseBookId(mediaId);
    if (bookId == null) return;
    await _openResolvedBook(
      () => _db.getBookWithDetails(bookId),
      autoPlay: autoPlay,
    );
  }

  Future<void> _openFromSearch(
    String query, {
    required bool autoPlay,
  }) async {
    if (_disposed) return;
    final books = await _db.getAllBooksWithDetails();
    final match = _androidAuto.findBestBookForSearch(books, query);
    if (match == null) return;
    await _openResolvedBook(() async => match, autoPlay: autoPlay);
  }

  Future<void> _openResolvedBook(
    Future<BookWithDetails?> Function() resolveBook, {
    required bool autoPlay,
  }) async {
    final details = await resolveBook();
    if (_disposed || details == null || details.chapters.isEmpty) return;

    if (_currentBook?.book.id == details.book.id) {
      if (autoPlay) {
        await play();
      } else {
        await _enqueue(() => _ensureSourceReadyLocked());
      }
      return;
    }

    await openBook(details, autoPlay: autoPlay);
  }

  @override
  Future<void> seek(Duration position) => _enqueue(() async {
        if (!await _ensureSourceReadyLocked()) return;
        final timeline = _timeline;
        if (timeline == null || timeline.chapters.isEmpty) return;
        final idx = timeline.isSingleFile
            ? _snapshot.currentChapterIndex.clamp(0, timeline.chapters.length - 1)
            : (_player.currentIndex ?? _lastChapterIdx)
                .clamp(0, timeline.chapters.length - 1);
        _smartRewind.markExplicitSeek();
        await _seekToTargetLocked(
          timeline.fromChapter(idx, position.inMilliseconds),
        );
        _emitLocalControl(LocalControlKind.seek);
      });

  Future<void> setPlaybackSpeed(double speed) => _enqueue(() async {
        if (_disposed) return;
        final clamped = normalizePlaybackSpeed(speed);
        if (clamped == _currentSpeed && _snapshot.playbackSpeed == clamped) {
          return;
        }
        _currentSpeed = clamped;
        if (_sourceReady) {
          await _player.setSpeed(clamped);
        }
        _syncOutputs(publishMediaItem: false);
        _emitLocalControl(LocalControlKind.speed);
        await _persistCurrentSpotLocked(
          force: true,
          persistEvenIfUnprepared: true,
        );
      });

  Future<void> skipBy(int deltaSeconds) => _enqueue(() async {
        if (!await _ensureSourceReadyLocked()) return;
        final timeline = _timeline;
        if (timeline == null) return;
        _smartRewind.markExplicitSeek();
        await _seekToTargetLocked(
          timeline.skipBy(_snapshot.globalPositionMs, deltaSeconds),
        );
        _emitLocalControl(LocalControlKind.skip, deltaSeconds: deltaSeconds);
      });

  Future<void> seekGlobal(int globalPositionMs) => _enqueue(() async {
        if (!await _ensureSourceReadyLocked()) return;
        final timeline = _timeline;
        if (timeline == null) return;
        _smartRewind.markExplicitSeek();
        await _seekToTargetLocked(timeline.fromGlobalMs(globalPositionMs));
        _emitLocalControl(LocalControlKind.seek);
      });

  Future<void> applyRemotePlaybackState({
    required bool playing,
    int? globalPositionMs,
    double? speed,
  }) =>
      _enqueue(
        () => _runAsRemoteLocked(() async {
          if (_disposed) return;
          _smartRewind.markExplicitSeek();
          if (!await _ensureSourceReadyLocked()) return;

          if (speed != null) {
            final clamped = normalizePlaybackSpeed(speed);
            if (clamped != _currentSpeed) {
              _currentSpeed = clamped;
              if (_sourceReady) {
                await _player.setSpeed(clamped);
              }
            }
          }

          if (globalPositionMs != null && _timeline != null) {
            await _seekToTargetLocked(
              _timeline!.fromGlobalMs(globalPositionMs),
              updateSleepTimer: false,
            );
          }

          if (playing && !_player.playing) {
            await _startPlayingLocked(emitControl: false);
          } else if (!playing && _player.playing) {
            _wasPlaying = false;
            await _player.pause();
            _syncOutputs(publishMediaItem: false);
            await _persistCurrentSpotLocked(force: true);
          } else {
            _syncOutputs(publishMediaItem: false);
          }
        }),
      );

  Future<void> jumpToChapter(
    int chapterIndex, {
    int positionInChapterMs = 0,
    bool autoPlay = true,
  }) =>
      _enqueue(() => _jumpToChapterLocked(
            chapterIndex,
            positionInChapterMs: positionInChapterMs,
            autoPlay: autoPlay,
          ));

  Future<void> _jumpToChapterLocked(
    int chapterIndex, {
    int positionInChapterMs = 0,
    bool autoPlay = true,
  }) async {
    if (!await _ensureSourceReadyLocked()) return;
    final timeline = _timeline;
    if (timeline == null || timeline.chapters.isEmpty) return;
    _smartRewind.markExplicitSeek();
    await _seekToTargetLocked(
      timeline.fromChapter(chapterIndex, positionInChapterMs),
    );
    if (autoPlay && !_player.playing) {
      await _startPlayingLocked(emitControl: false);
    }
    _emitLocalControl(LocalControlKind.seek);
  }

  Future<void> jumpToPreviousChapter() => _enqueue(() async {
        final snap = _snapshot;
        final targetIdx = snap.positionInChapterMs > 3000
            ? snap.currentChapterIndex
            : (snap.currentChapterIndex > 0 ? snap.currentChapterIndex - 1 : 0);
        await _jumpToChapterLocked(targetIdx, autoPlay: _player.playing);
      });

  Future<void> jumpToNextChapter() => _enqueue(() async {
        final snap = _snapshot;
        final count = _timeline?.chapters.length ?? 0;
        if (snap.currentChapterIndex + 1 < count) {
          await _jumpToChapterLocked(
            snap.currentChapterIndex + 1,
            autoPlay: _player.playing,
          );
        }
      });

  Future<void> _seekToTargetLocked(
    TimelineTarget target, {
    bool updateSleepTimer = true,
  }) async {
    final timeline = _timeline;
    if (timeline == null || _disposed) return;

    _lastChapterIdx = target.chapterIndex;
    if (updateSleepTimer) {
      _sleepTimer.onManualNavigation(
        bookId: _currentBook?.book.id,
        chapterIndex: target.chapterIndex,
      );
    }

    if (timeline.isSingleFile) {
      await _player.seek(Duration(milliseconds: target.fileSeekPositionMs));
    } else {
      await _player.seek(
        Duration(milliseconds: target.fileSeekPositionMs),
        index: target.chapterIndex,
      );
    }
    if (_disposed) return;

    _syncOutputs(explicitTarget: target, clearError: true);
    await _persistCurrentSpotLocked(force: true, explicitTarget: target);
  }

  void _onPositionTick(Duration filePos) {
    if (!_sourceReady || _disposed) return;
    final timeline = _timeline;
    if (timeline == null) return;

    final fileMs = filePos.inMilliseconds;
    final chIdx = timeline.findChapterIndexForFilePosition(
      _player.currentIndex,
      fileMs,
    );

    _handleActiveChapterTransition(chIdx);

    final chapter = timeline.chapters[chIdx];
    final posInChapter = timeline.isSingleFile
        ? (fileMs - chapter.startOffsetMs).clamp(0, 1 << 30)
        : fileMs.clamp(0, 1 << 30);
    final globalMs = timeline.toGlobalMs(chIdx, posInChapter);

    final playing = _player.playing;
    _watchForChapterEnd(timeline, chIdx, fileMs, playing);
    if (_snapshot.book?.book.id == _currentBook?.book.id &&
        _snapshot.currentChapterIndex == chIdx &&
        _snapshot.positionInChapterMs == posInChapter &&
        _snapshot.globalPositionMs == globalMs &&
        _snapshot.isPlaying == playing &&
        _snapshot.playbackSpeed == _currentSpeed &&
        !_snapshot.isLoading) {
      return;
    }

    _setSnapshot(
      ActivePlaybackSnapshot(
        book: _currentBook,
        timeline: timeline,
        currentChapterIndex: chIdx,
        positionInChapterMs: posInChapter,
        globalPositionMs: globalMs,
        isPlaying: playing,
        isLoading: false,
        playbackSpeed: _currentSpeed,
      ),
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    if (playing && now - _lastPersistedAtMs >= _persistIntervalMs) {
      _enqueueDetached(() => _persistCurrentSpotLocked());
    }
  }

  /// Lets an end-of-chapter sleep timer stop just before the boundary rather
  /// than after the next chapter has started.
  void _watchForChapterEnd(
    BookTimeline timeline,
    int chIdx,
    int fileMs,
    bool playing,
  ) {
    if (_sleepTimer.currentState.mode != SleepTimerMode.endOfChapter) return;
    // The last chapter ends with the book, which stops on its own.
    final isLast = chIdx >= timeline.chapters.length - 1;
    final fileDurationMs = _player.duration?.inMilliseconds;
    final int? endFileMs;
    if (timeline.isSingleFile) {
      endFileMs = isLast ? null : timeline.chapters[chIdx + 1].startOffsetMs;
    } else {
      // The file's real length; the stored one may be an estimate.
      endFileMs = isLast
          ? null
          : (fileDurationMs != null && fileDurationMs > 0
              ? fileDurationMs
              : timeline.chapters[chIdx].durationMs);
    }
    final speed = _currentSpeed > 0 ? _currentSpeed : 1.0;
    _sleepTimer.onChapterProgress(
      bookId: _currentBook?.book.id,
      chapterIndex: chIdx,
      untilChapterEnd: endFileMs == null
          ? const Duration(days: 1)
          : Duration(milliseconds: ((endFileMs - fileMs) / speed).round()),
      playing: playing,
    );
  }

  void _handleChapterIndexChanged(int? idx) {
    if (!_sourceReady || _disposed) return;
    final timeline = _timeline;
    if (timeline == null || idx == null || timeline.isSingleFile) return;
    final clamped = idx.clamp(0, timeline.chapters.length - 1);
    if (_handleActiveChapterTransition(clamped)) {
      _enqueueDetached(() => _persistCurrentSpotLocked(force: true));
    }
  }

  bool _handleActiveChapterTransition(int newIdx) {
    if (newIdx == _lastChapterIdx) return false;
    final previousIdx = _lastChapterIdx;
    _lastChapterIdx = newIdx;
    _syncOutputs(publishSnapshot: false, mediaChapterIndex: newIdx);
    if (newIdx > previousIdx) {
      _sleepTimer.onNaturalChapterAdvance(
        bookId: _currentBook?.book.id,
        newChapterIndex: newIdx,
      );
    }
    return true;
  }

  Future<void> _maybeSyncMeasuredDurationLocked(int durationMs) async {
    if (!_sourceReady || _disposed) return;
    final book = _currentBook;
    final timeline = _timeline;
    if (book == null || timeline == null || timeline.isSingleFile) return;

    final idx = (_player.currentIndex ?? _lastChapterIdx)
        .clamp(0, timeline.chapters.length - 1);
    final chapter = timeline.chapters[idx];
    if (chapter.durationMs <= 0) {
      await _db.updateChapterDuration(book.book.id, chapter.id, durationMs);
    }
  }

  Future<void> _handleBookCompletedLocked() async {
    _sleepTimer.onBookCompleted();
    await _persistCurrentSpotLocked(force: true, markFinished: true);
  }

  Future<void> persistCurrentSpot({
    bool force = false,
    TimelineTarget? explicitTarget,
    bool markFinished = false,
  }) =>
      _enqueue(
        () => _persistCurrentSpotLocked(
          force: force,
          explicitTarget: explicitTarget,
          markFinished: markFinished,
        ),
      );

  Future<void> _persistCurrentSpotLocked({
    bool force = false,
    TimelineTarget? explicitTarget,
    bool markFinished = false,
    bool persistEvenIfUnprepared = false,
  }) async {
    if (_disposed ||
        (!_sourceReady && explicitTarget == null && !persistEvenIfUnprepared)) {
      return;
    }
    final book = _currentBook;
    final timeline = _timeline;
    if (book == null || timeline == null || timeline.chapters.isEmpty) return;

    final bookId = book.book.id;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastPersistedAtMs < _persistIntervalMs) return;
    _lastPersistedAtMs = now;

    final snap = _snapshot;
    final chIdx = explicitTarget?.chapterIndex ??
        snap.currentChapterIndex.clamp(0, timeline.chapters.length - 1);
    final ch = explicitTarget?.chapter ?? timeline.chapters[chIdx];
    final posInCh =
        explicitTarget?.positionInChapterMs ?? snap.positionInChapterMs;
    final globalMs = explicitTarget?.globalPositionMs ?? snap.globalPositionMs;
    final allChaptersMeasured =
        timeline.chapters.every((c) => c.durationMs > 0);

    // Saves also happen when nothing was played (e.g. the app going to the
    // background while paused). Those must not count as listening, or this
    // device would wrongly look more recent than an imported backup.
    final previous = book.playbackState;
    final movedSinceSave = explicitTarget != null ||
        previous == null ||
        previous.globalPositionMs != globalMs;

    final record = PlaybackStateRecord(
      bookId: bookId,
      currentChapterId: ch.id,
      positionInChapterMs: posInCh,
      globalPositionMs: globalMs,
      lastPlayedAtMs: movedSinceSave ? now : previous.lastPlayedAtMs,
      isFinished: markFinished ||
          (allChaptersMeasured &&
              timeline.totalDurationMs > 0 &&
              globalMs >= timeline.totalDurationMs - 1500),
      playbackSpeed: _currentSpeed,
    );
    await _db.savePlaybackState(record);
    final latest = _currentBook;
    if (_disposed || latest == null || latest.book.id != bookId) return;
    _currentBook = BookWithDetails(
      book: latest.book,
      chapters: latest.chapters,
      playbackState: record,
      bookmarks: latest.bookmarks,
    );
  }

  /// Derives UI snapshot, platform `mediaItem`, and `playbackState` from the
  /// handler's current book, timeline, player, and settings in one place.
  void _syncOutputs({
    bool? isLoading,
    TimelineTarget? explicitTarget,
    bool clearError = false,
    bool publishSnapshot = true,
    bool publishMediaItem = true,
    int? mediaChapterIndex,
  }) {
    if (publishSnapshot) {
      final snap = _snapshot;
      _setSnapshot(
        ActivePlaybackSnapshot(
          book: _currentBook,
          timeline: _timeline,
          currentChapterIndex:
              explicitTarget?.chapterIndex ?? snap.currentChapterIndex,
          positionInChapterMs:
              explicitTarget?.positionInChapterMs ?? snap.positionInChapterMs,
          globalPositionMs:
              explicitTarget?.globalPositionMs ?? snap.globalPositionMs,
          isPlaying: _player.playing,
          isLoading: isLoading ?? snap.isLoading,
          playbackSpeed: _currentSpeed,
          errorMessage: clearError ? null : snap.errorMessage,
        ),
      );
    }
    if (publishMediaItem) {
      final book = _currentBook;
      if (book != null && book.chapters.isNotEmpty) {
        final idx = (mediaChapterIndex ??
                explicitTarget?.chapterIndex ??
                _snapshot.currentChapterIndex)
            .clamp(0, book.chapters.length - 1);
        mediaItem.add(_mediaItemForChapter(book.book, book.chapters[idx]));
        _publishChapterQueueIfChanged(book);
      }
    }
    _publishAudioServiceState();
  }

  void _publishChapterQueueIfChanged(BookWithDetails book) {
    final sig = StringBuffer()
      ..write(book.book.id)
      ..write('|')
      ..write(book.book.displayTitle)
      ..write('|')
      ..write(book.book.coverPath ?? '');
    for (final ch in book.chapters) {
      sig
        ..write('|')
        ..write(ch.id)
        ..write(':')
        ..write(ch.title)
        ..write(':')
        ..write(ch.durationMs);
    }
    final nextSig = sig.toString();
    if (nextSig == _publishedQueueSignature) return;
    _publishedQueueSignature = nextSig;
    queueTitle.add(book.book.displayTitle);
    queue.add([
      for (final ch in book.chapters) _mediaItemForChapter(book.book, ch),
    ]);
  }

  MediaItem _mediaItemForChapter(Book book, Chapter ch) {
    return MediaItem(
      id: ch.id,
      album: book.displayTitle,
      title: cleanChapterTitle(
        ch.title,
        bookTitle: book.displayTitle,
        rawAlbum: book.rawAlbum,
      ),
      artist: book.creditLine,
      duration: ch.durationMs > 0 ? Duration(milliseconds: ch.durationMs) : null,
      artUri: resolveCoverArtUri(book.coverPath),
    );
  }

  void _publishAudioServiceState() {
    final snap = _snapshot;
    final ch = snap.currentChapter;
    final posMs = snap.positionInChapterMs;

    if (_player.playing) {
      _setHasMediaForeground(audioServiceActive);
    } else if (_stopForegroundOnPause) {
      _setHasMediaForeground(false);
    }

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl(
            androidIcon: 'drawable/ic_media_replay',
            label: 'Back ${_settings.skipBackSeconds}s',
            action: MediaAction.rewind,
          ),
          if (_player.playing) MediaControl.pause else MediaControl.play,
          MediaControl(
            androidIcon: 'drawable/ic_media_forward_arrow',
            label: 'Forward ${_settings.skipForwardSeconds}s',
            action: MediaAction.fastForward,
          ),
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.rewind,
          MediaAction.fastForward,
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
          MediaAction.skipToQueueItem,
        },
        androidCompactActionIndices: const [0, 1, 2],
        queueIndex: snap.book != null && snap.book!.chapters.isNotEmpty
            ? snap.currentChapterIndex.clamp(0, snap.book!.chapters.length - 1)
            : null,
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: _player.playing,
        updatePosition: Duration(milliseconds: posMs),
        bufferedPosition:
            ch != null ? _player.bufferedPosition : Duration.zero,
        speed: _currentSpeed,
      ),
    );
  }

  Future<void> disposeHandler() async {
    if (_disposed) return;
    await _commandQueue.catchError((Object _, StackTrace _) {});
    try {
      await _persistCurrentSpotLocked(force: true);
    } catch (e) {
      // Still release the player and streams below.
      vlog('player', 'Saving the final position failed', e);
    }
    _disposed = true;
    _duckSafetyTimer?.cancel();
    _duckSafetyTimer = null;
    await _settingsSub?.cancel();
    await _booksSub?.cancel();
    await _posSub?.cancel();
    await _stateSub?.cancel();
    await _errorSub?.cancel();
    await _idxSub?.cancel();
    await _durSub?.cancel();
    await _interruptionSub?.cancel();
    await _noisySub?.cancel();
    for (final sink in _childrenSinks.values) {
      sink.close();
    }
    _childrenSinks.clear();
    await _player.dispose();
    await _sleepTimerController?.dispose();
    await _localControlController.close();
    await _snapshotController.close();
  }
}
