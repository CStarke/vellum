import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import '../../features/player/sleep_timer.dart';
import '../../features/player/vellum_audio_handler.dart';
import '../../state/vellum_providers.dart';
import '../screens/now_playing_screen.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';
import 'book_cover.dart';
import 'play_pause_button.dart';
import 'skip_arrow_icon.dart';

class MiniPlayerBar extends ConsumerStatefulWidget {
  const MiniPlayerBar({super.key});

  /// Room to leave under a list so its last row scrolls clear of the bar,
  /// on top of the system's own navigation area.
  static const double clearance = 96;

  @override
  ConsumerState<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends ConsumerState<MiniPlayerBar> {
  ProviderSubscription<AsyncValue<ActivePlaybackSnapshot>>? _snapSub;
  ProviderSubscription<AsyncValue<SleepTimerState>>? _sleepTimerSub;
  ActivePlaybackSnapshot? _snapshot;
  SleepTimerState _sleepTimer = const SleepTimerState.off();

  @override
  void initState() {
    super.initState();
    _snapshot = ref.read(playbackSnapshotProvider).value;
    _sleepTimer =
        ref.read(sleepTimerProvider).value ?? const SleepTimerState.off();
    // Subscribe manually so Riverpod 3's TickerMode-based watch pausing does
    // not freeze MiniPlayerBar while covered by NowPlayingScreen.
    _snapSub = ref.listenManual<AsyncValue<ActivePlaybackSnapshot>>(
      playbackSnapshotProvider,
      (_, next) {
        final value = next.value;
        if (!mounted || identical(value, _snapshot)) return;
        setState(() => _snapshot = value);
      },
    );
    _sleepTimerSub = ref.listenManual<AsyncValue<SleepTimerState>>(
      sleepTimerProvider,
      (_, next) {
        final value = next.value ?? const SleepTimerState.off();
        if (!mounted || value == _sleepTimer) return;
        setState(() => _sleepTimer = value);
      },
    );
  }

  @override
  void dispose() {
    _snapSub?.close();
    _sleepTimerSub?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snapshot;
    final bookDetails = snap?.book;
    if (snap == null || bookDetails == null) {
      return const SizedBox.shrink();
    }

    final backSec = ref.watch(
      settingsProvider.select((s) => s.value?.skipBackSeconds ?? 15),
    );
    final accent = Theme.of(context).colorScheme.primary;
    final currentChapter = snap.currentChapter;
    final chapterLabel = currentChapter == null
        ? ''
        : formatChapterBadgeTitle(
            chapterIndex: snap.currentChapterIndex,
            rawTitle: currentChapter.title,
            bookTitle: bookDetails.book.displayTitle,
            rawAlbum: bookDetails.book.rawAlbum,
          );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(vellumCornerRadius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: GestureDetector(
            onVerticalDragEnd: (details) {
              if ((details.primaryVelocity ?? 0) < -240) {
                openNowPlayingScreen(context);
              }
            },
            child: Material(
              color: VellumPalette.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(vellumCornerRadius),
                side: const BorderSide(color: VellumPalette.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: VellumNoSplashInkWell(
                          borderRadius: BorderRadius.circular(vellumCornerRadius),
                          onTap: () => openNowPlayingScreen(context),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 50,
                                  height: 50,
                                  child: BookCover(
                                    book: bookDetails.book,
                                    borderRadius: 2,
                                  ),
                                ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      bookDetails.book.displayTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: VellumPalette.textPrimary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                    if (chapterLabel.isNotEmpty ||
                                        _sleepTimer.isActive)
                                      Row(
                                        children: [
                                          if (chapterLabel.isNotEmpty)
                                            Flexible(
                                              child: Text(
                                                chapterLabel,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: VellumPalette
                                                      .textSecondary,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                          if (_sleepTimer.isActive) ...[
                                            if (chapterLabel.isNotEmpty)
                                              const Text(
                                                '  •  ',
                                                style: TextStyle(
                                                  color:
                                                      VellumPalette.textMuted,
                                                  fontSize: 11.5,
                                                ),
                                              ),
                                            Icon(
                                              Icons.bedtime_rounded,
                                              size: 11.5,
                                              color: accent,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              _sleepTimer.mode ==
                                                      SleepTimerMode
                                                          .endOfChapter
                                                  ? 'Ch end'
                                                  : formatDuration(
                                                      _sleepTimer.remaining
                                                          .inMilliseconds,
                                                    ),
                                              style: vellumTabularStyle
                                                  .copyWith(
                                                color: accent,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SkipArrowButton(
                      seconds: backSec,
                      isForward: false,
                      size: 28,
                      fontSize: 9,
                      onTap: () =>
                          ref.read(audioHandlerProvider).skipBy(-backSec),
                    ),
                    PlayPauseButton(
                      isPlaying: snap.isPlaying,
                      isLoading: snap.isLoading,
                      size: 40,
                      iconSize: 22,
                      onTap: () {
                        final handler = ref.read(audioHandlerProvider);
                        snap.isPlaying ? handler.pause() : handler.play();
                      },
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
                // The ledge the book stands on, with progress inlaid.
                SizedBox(
                  height: 11,
                  child: CustomPaint(
                    painter: const WoodPlankPainter(seed: 7, grainLines: 4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Center(
                        child: GiltProgressBar(value: snap.progressFraction),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}


