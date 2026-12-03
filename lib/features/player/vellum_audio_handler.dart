import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import '../../core/db/vellum_database.dart';
import '../../core/models/audiobook.dart';
import '../../core/utils/title_cleaner.dart';
import 'book_timeline.dart';

class ActivePlaybackSnapshot {
  const ActivePlaybackSnapshot({
    this.book,
    this.timeline,
    this.currentChapterIndex = 0,
    this.positionInChapterMs = 0,
    this.globalPositionMs = 0,
    this.isPlaying = false,
    this.isLoading = false,
    this.errorMessage,
  });

  final BookWithDetails? book;
  final BookTimeline? timeline;
  final int currentChapterIndex;
  final int positionInChapterMs;
  final int globalPositionMs;
  final bool isPlaying;
  final bool isLoading;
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

class VellumAudioHandler extends BaseAudioHandler {
  VellumAudioHandler._(this._db) {
    _bindPlayerStreams();
  }

  final VellumDatabase _db;
  final AudioPlayer _player = AudioPlayer();

  final StreamController<ActivePlaybackSnapshot> _snapshotController =
      StreamController<ActivePlaybackSnapshot>.broadcast();
  ActivePlaybackSnapshot _snapshot = const ActivePlaybackSnapshot();

  ActivePlaybackSnapshot get currentSnapshot => _snapshot;
  Stream<ActivePlaybackSnapshot> get snapshotStream =>
      _snapshotController.stream;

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
  bool _playerPrepared = false;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<int?>? _idxSub;
  StreamSubscription<Duration?>? _durSub;

  static Future<VellumAudioHandler> create(VellumDatabase db) async {
    if (Platform.isWindows || Platform.isLinux) {
      JustAudioMediaKit.title = 'Vellum';
      JustAudioMediaKit.ensureInitialized(
        windows: true,
        linux: true,
      );
    }

    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.speech());
      final handler = await AudioService.init<VellumAudioHandler>(
        builder: () => VellumAudioHandler._(db),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'dev.vellum.vellum.playback',
          androidNotificationChannelName: 'Vellum Playback',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
        ),
      );
      await handler.refreshSettings();
      await handler.restoreLastPlayedBook();
      return handler;
    }

    final handler = VellumAudioHandler._(db);
    await handler.refreshSettings();
    await handler.restoreLastPlayedBook();
    return handler;
  }

  Future<void> restoreLastPlayedBook() async {
    final last = await _db.getMostRecentlyPlayedBook();
    if (last == null || last.chapters.isEmpty) return;

    _currentBook = last;
    _timeline = BookTimeline(last.chapters);
    final initialGlobal = last.playbackState?.globalPositionMs ?? 0;
    final target = _timeline!.fromGlobalMs(initialGlobal);
    _lastChapterIdx = target.chapterIndex;
    _playerPrepared = false;

    _setSnapshot(
      ActivePlaybackSnapshot(
        book: last,
        timeline: _timeline,
        currentChapterIndex: target.chapterIndex,
        positionInChapterMs: target.positionInChapterMs,
        globalPositionMs: target.globalPositionMs,
        isPlaying: false,
        isLoading: false,
      ),
    );
    _updateMediaItemForChapter(target.chapterIndex);
    _publishAudioServiceState();
  }

  Future<void> clearIfBookMissing() async {
    final current = _currentBook;
    if (current == null) return;
    final exists = await _db.getBookWithDetails(current.book.id);
    if (exists == null) {
      await _player.stop();
      _currentBook = null;
      _timeline = null;
      _playerPrepared = false;
      _setSnapshot(const ActivePlaybackSnapshot());
    }
  }

  Future<bool> _ensurePlayerPrepared() async {
    if (_playerPrepared) return true;
    final book = _currentBook;
    if (book == null || book.chapters.isEmpty) return false;
    await openBook(
      book,
      autoPlay: false,
      overrideGlobalMs: _snapshot.globalPositionMs,
    );
    return _playerPrepared;
  }

  Future<void> refreshSettings() async {
    _settings = await _db.getSettings();
    _publishAudioServiceState();
  }

  void updateCurrentBookMetadata(Book updatedBook) {
    final current = _currentBook;
    if (current == null || current.book.id != updatedBook.id) return;
    final updatedDetails = BookWithDetails(
      book: updatedBook,
      chapters: current.chapters,
      playbackState: current.playbackState,
      bookmarks: current.bookmarks,
    );
    _currentBook = updatedDetails;
    _setSnapshot(
      ActivePlaybackSnapshot(
        book: updatedDetails,
        timeline: _snapshot.timeline,
        currentChapterIndex: _snapshot.currentChapterIndex,
        positionInChapterMs: _snapshot.positionInChapterMs,
        globalPositionMs: _snapshot.globalPositionMs,
        isPlaying: _snapshot.isPlaying,
        isLoading: _snapshot.isLoading,
        errorMessage: _snapshot.errorMessage,
      ),
    );
    _updateMediaItemForChapter(_snapshot.currentChapterIndex);
  }

  void _bindPlayerStreams() {
    _posSub = _player.positionStream.listen((pos) {
      _onPositionTick(pos);
    });
    _stateSub = _player.playerStateStream.listen((playerState) {
      if (playerState.processingState == ProcessingState.completed) {
        _handleBookCompleted();
      }
      _emitSnapshot();
      _publishAudioServiceState();
    });
    _idxSub = _player.currentIndexStream.listen((idx) {
      _handleChapterIndexChanged(idx);
    });
    _durSub = _player.durationStream.listen((dur) {
      _maybeSyncMeasuredDuration(dur);
    });
  }

  Future<void> openBook(
    BookWithDetails details, {
    bool autoPlay = true,
    int? overrideGlobalMs,
  }) async {
    if (details.chapters.isEmpty) return;

    // Persist previous book before switching.
    await persistCurrentSpot(force: true);

    _currentBook = details;
    _timeline = BookTimeline(details.chapters);
    _settings = await _db.getSettings();

    final initialGlobal =
        overrideGlobalMs ?? details.playbackState?.globalPositionMs ?? 0;
    final target = _timeline!.fromGlobalMs(initialGlobal);
    _lastChapterIdx = target.chapterIndex;

    _setSnapshot(
      ActivePlaybackSnapshot(
        book: details,
        timeline: _timeline,
        currentChapterIndex: target.chapterIndex,
        positionInChapterMs: target.positionInChapterMs,
        globalPositionMs: target.globalPositionMs,
        isPlaying: false,
        isLoading: true,
      ),
    );

    try {
      if (_timeline!.isSingleFile) {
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

      _playerPrepared = true;
      _updateMediaItemForChapter(target.chapterIndex);
      _emitSnapshot(isLoading: false);
      _publishAudioServiceState();

      if (autoPlay) {
        await play();
      }
    } catch (e) {
      _playerPrepared = false;
      _setSnapshot(
        ActivePlaybackSnapshot(
          book: details,
          timeline: _timeline,
          currentChapterIndex: target.chapterIndex,
          positionInChapterMs: target.positionInChapterMs,
          globalPositionMs: target.globalPositionMs,
          isPlaying: false,
          isLoading: false,
          errorMessage: 'Unable to open audio file: $e',
        ),
      );
    }
  }

  @override
  Future<void> play() async {
    if (!await _ensurePlayerPrepared()) return;
    await _player.play();
    _emitSnapshot();
    _publishAudioServiceState();
  }

  @override
  Future<void> pause() async {
    await _player.pause();
    await persistCurrentSpot(force: true);
    _emitSnapshot();
    _publishAudioServiceState();
  }

  @override
  Future<void> stop() async {
    await persistCurrentSpot(force: true);
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> rewind() async {
    await skipBy(-_settings.skipBackSeconds);
  }

  @override
  Future<void> fastForward() async {
    await skipBy(_settings.skipForwardSeconds);
  }

  @override
  Future<void> skipToPrevious() => jumpToPreviousChapter();

  @override
  Future<void> skipToNext() => jumpToNextChapter();

  @override
  Future<void> seek(Duration position) async {
    final timeline = _timeline;
    if (timeline == null) return;
    if (timeline.isSingleFile) {
      await seekGlobal(position.inMilliseconds);
    } else {
      final idx = (_player.currentIndex ?? _lastChapterIdx)
          .clamp(0, timeline.chapters.length - 1);
      final targetGlobal = timeline.toGlobalMs(idx, position.inMilliseconds);
      await seekGlobal(targetGlobal);
    }
  }

  Future<void> skipBy(int deltaSeconds) async {
    if (!await _ensurePlayerPrepared()) return;
    final timeline = _timeline;
    if (timeline == null) return;
    final currentGlobal = _snapshot.globalPositionMs;
    final target = timeline.skipBy(currentGlobal, deltaSeconds);
    await _seekToTarget(target);
  }

  Future<void> seekGlobal(int globalPositionMs) async {
    if (!await _ensurePlayerPrepared()) return;
    final timeline = _timeline;
    if (timeline == null) return;
    final target = timeline.fromGlobalMs(globalPositionMs);
    await _seekToTarget(target);
  }

  Future<void> jumpToChapter(
    int chapterIndex, {
    int positionInChapterMs = 0,
    bool autoPlay = true,
  }) async {
    if (!await _ensurePlayerPrepared()) return;
    final timeline = _timeline;
    if (timeline == null || timeline.chapters.isEmpty) return;
    final idx = chapterIndex.clamp(0, timeline.chapters.length - 1);
    final global = timeline.toGlobalMs(idx, positionInChapterMs);
    await _seekToTarget(timeline.fromGlobalMs(global));
    if (autoPlay && !_player.playing) {
      await play();
    }
  }

  Future<void> jumpToPreviousChapter() async {
    final snap = _snapshot;
    if (snap.positionInChapterMs > 3000) {
      await jumpToChapter(snap.currentChapterIndex, autoPlay: _player.playing);
    } else if (snap.currentChapterIndex > 0) {
      await jumpToChapter(snap.currentChapterIndex - 1, autoPlay: _player.playing);
    } else {
      await jumpToChapter(0, autoPlay: _player.playing);
    }
  }

  Future<void> jumpToNextChapter() async {
    final snap = _snapshot;
    final count = _timeline?.chapters.length ?? 0;
    if (snap.currentChapterIndex + 1 < count) {
      await jumpToChapter(snap.currentChapterIndex + 1, autoPlay: _player.playing);
    }
  }

  Future<void> _seekToTarget(TimelineTarget target) async {
    final timeline = _timeline;
    if (timeline == null) return;

    if (timeline.isSingleFile) {
      await _player.seek(Duration(milliseconds: target.fileSeekPositionMs));
    } else {
      await _player.seek(
        Duration(milliseconds: target.fileSeekPositionMs),
        index: target.chapterIndex,
      );
    }
    _lastChapterIdx = target.chapterIndex;
    _updateMediaItemForChapter(target.chapterIndex);
    await persistCurrentSpot(
      force: true,
      explicitTarget: target,
    );
    _emitSnapshot(explicitTarget: target);
    _publishAudioServiceState();
  }

  void _onPositionTick(Duration filePos) {
    final timeline = _timeline;
    if (timeline == null) return;

    final fileMs = filePos.inMilliseconds;
    final chIdx = timeline.findChapterIndexForFilePosition(
      _player.currentIndex,
      fileMs,
    );

    if (chIdx != _lastChapterIdx) {
      _lastChapterIdx = chIdx;
      _updateMediaItemForChapter(chIdx);
    }

    final chapter = timeline.chapters[chIdx];
    final posInChapter = timeline.isSingleFile
        ? (fileMs - chapter.startOffsetMs).clamp(0, 1 << 30)
        : fileMs.clamp(0, 1 << 30);
    final globalMs = timeline.toGlobalMs(chIdx, posInChapter);

    _setSnapshot(
      ActivePlaybackSnapshot(
        book: _currentBook,
        timeline: timeline,
        currentChapterIndex: chIdx,
        positionInChapterMs: posInChapter,
        globalPositionMs: globalMs,
        isPlaying: _player.playing,
        isLoading: false,
      ),
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    if (_player.playing && now - _lastPersistedAtMs >= 4000) {
      persistCurrentSpot();
    }
  }

  void _handleChapterIndexChanged(int? idx) {
    final timeline = _timeline;
    if (timeline == null || idx == null || timeline.isSingleFile) return;
    final clamped = idx.clamp(0, timeline.chapters.length - 1);
    if (clamped != _lastChapterIdx) {
      _lastChapterIdx = clamped;
      _updateMediaItemForChapter(clamped);
      persistCurrentSpot(force: true);
    }
  }

  Future<void> _maybeSyncMeasuredDuration(Duration? dur) async {
    final book = _currentBook;
    final timeline = _timeline;
    if (book == null || timeline == null || dur == null || dur.inMilliseconds <= 0) {
      return;
    }

    final idx = (_player.currentIndex ?? _lastChapterIdx)
        .clamp(0, timeline.chapters.length - 1);
    final chapter = timeline.chapters[idx];
    if (!timeline.isSingleFile && chapter.durationMs <= 0) {
      await _db.updateChapterDuration(
        book.book.id,
        chapter.id,
        dur.inMilliseconds,
      );
      final refreshed = await _db.getBookWithDetails(book.book.id);
      if (refreshed != null) {
        _currentBook = refreshed;
        _timeline = BookTimeline(refreshed.chapters);
        _emitSnapshot();
      }
    }
  }

  Future<void> _handleBookCompleted() async {
    await persistCurrentSpot(force: true, markFinished: true);
  }

  Future<void> persistCurrentSpot({
    bool force = false,
    TimelineTarget? explicitTarget,
    bool markFinished = false,
  }) async {
    if (!_playerPrepared && explicitTarget == null) return;
    final book = _currentBook;
    final timeline = _timeline;
    if (book == null || timeline == null || timeline.chapters.isEmpty) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastPersistedAtMs < 3500) return;
    _lastPersistedAtMs = now;

    final snap = _snapshot;
    final chIdx = explicitTarget?.chapterIndex ??
        snap.currentChapterIndex.clamp(0, timeline.chapters.length - 1);
    final ch = explicitTarget?.chapter ?? timeline.chapters[chIdx];
    final posInCh = explicitTarget?.positionInChapterMs ?? snap.positionInChapterMs;
    final globalMs = explicitTarget?.globalPositionMs ?? snap.globalPositionMs;

    final record = PlaybackStateRecord(
      bookId: book.book.id,
      currentChapterId: ch.id,
      positionInChapterMs: posInCh,
      globalPositionMs: globalMs,
      lastPlayedAtMs: now,
      isFinished: markFinished ||
          (timeline.totalDurationMs > 0 &&
              globalMs >= timeline.totalDurationMs - 1500),
    );
    await _db.savePlaybackState(record);
    _currentBook = BookWithDetails(
      book: book.book,
      chapters: book.chapters,
      playbackState: record,
      bookmarks: book.bookmarks,
    );
  }

  void _emitSnapshot({
    bool? isLoading,
    TimelineTarget? explicitTarget,
  }) {
    final snap = _snapshot;
    _setSnapshot(
      ActivePlaybackSnapshot(
        book: _currentBook,
        timeline: _timeline,
        currentChapterIndex:
            explicitTarget?.chapterIndex ?? snap.currentChapterIndex,
        positionInChapterMs:
            explicitTarget?.positionInChapterMs ?? snap.positionInChapterMs,
        globalPositionMs: explicitTarget?.globalPositionMs ?? snap.globalPositionMs,
        isPlaying: _player.playing,
        isLoading: isLoading ?? snap.isLoading,
      ),
    );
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
      artUri: book.coverPath != null ? Uri.file(book.coverPath!) : null,
    );
  }

  void _updateMediaItemForChapter(int chapterIndex) {
    final book = _currentBook;
    if (book == null || book.chapters.isEmpty) return;
    final idx = chapterIndex.clamp(0, book.chapters.length - 1);
    mediaItem.add(_mediaItemForChapter(book.book, book.chapters[idx]));
  }

  void _publishAudioServiceState() {
    final snap = _snapshot;
    final ch = snap.currentChapter;
    final posMs = (_timeline?.isSingleFile ?? false)
        ? snap.globalPositionMs
        : snap.positionInChapterMs;

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.rewind,
          if (_player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.fastForward,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.rewind,
          MediaAction.fastForward,
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: _player.playing,
        updatePosition: Duration(milliseconds: posMs),
        bufferedPosition: ch != null
            ? _player.bufferedPosition
            : Duration.zero,
        speed: 1.0,
      ),
    );
  }

  Future<void> disposeHandler() async {
    await persistCurrentSpot(force: true);
    await _posSub?.cancel();
    await _stateSub?.cancel();
    await _idxSub?.cancel();
    await _durSub?.cancel();
    await _player.dispose();
    await _snapshotController.close();
  }
}
