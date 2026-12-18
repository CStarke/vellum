import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import '../../features/group_listen/group_listen_controller.dart';
import '../../features/player/sleep_timer.dart';
import '../../features/player/vellum_audio_handler.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/bookmark_sheet.dart';
import '../widgets/group_listen_sheet.dart';
import '../widgets/play_pause_button.dart';
import '../widgets/playback_speed_sheet.dart';
import '../widgets/skip_arrow_icon.dart';
import '../widgets/sleep_timer_sheet.dart';
import 'book_detail_screen.dart';

Route<void>? _activeNowPlayingRoute;

/// Pushes [NowPlayingScreen] sliding cleanly up from the bottom without
/// darkening the screen behind.
Route<void> _buildNowPlayingRoute() {
  return PageRouteBuilder<void>(
    settings: const RouteSettings(name: '/now_playing'),
    opaque: false,
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, _, _) => const NowPlayingScreen(),
    transitionsBuilder: (_, animation, _, child) => SlideTransition(
      position: animation.drive(
        Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).chain(
          CurveTween(curve: Curves.easeOutCubic),
        ),
      ),
      child: child,
    ),
  );
}

/// Pushes [NowPlayingScreen] only if the caller's route is currently active
/// and a [NowPlayingScreen] is not already on top of the navigator stack.
void openNowPlayingScreen(BuildContext context) {
  if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
  if (_activeNowPlayingRoute?.isCurrent ?? false) return;
  final route = _buildNowPlayingRoute();
  _activeNowPlayingRoute = route;
  Navigator.of(context).push(route).whenComplete(() {
    if (identical(_activeNowPlayingRoute, route)) {
      _activeNowPlayingRoute = null;
    }
  });
}

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen>
    with SingleTickerProviderStateMixin {
  double? _draggingChapterMs;
  bool _showBookProgress = false;
  final ValueNotifier<double> _dismissDragDy = ValueNotifier<double>(0);
  late final AnimationController _snapBackController;
  Animation<double>? _snapBackAnim;
  Timer? _activityHideTimer;
  String? _activityText;
  bool _activityVisible = false;

  @override
  void initState() {
    super.initState();
    _snapBackController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(() {
        if (_snapBackAnim != null && mounted) {
          _dismissDragDy.value = _snapBackAnim!.value;
        }
      });
  }

  @override
  void dispose() {
    _activityHideTimer?.cancel();
    _dismissDragDy.dispose();
    _snapBackController.dispose();
    super.dispose();
  }

  void _showRemoteActivity(String message) {
    _activityHideTimer?.cancel();
    setState(() {
      _activityText = message;
      _activityVisible = true;
    });
    _activityHideTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted) {
        setState(() => _activityVisible = false);
      }
    });
  }

  void _onDismissDragUpdate(DragUpdateDetails details) {
    if (_snapBackController.isAnimating) {
      _snapBackController.stop();
    }
    _dismissDragDy.value =
        (_dismissDragDy.value + details.delta.dy).clamp(0.0, 600.0);
  }

  void _onDismissDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final dragDy = _dismissDragDy.value;
    if (dragDy > 110 || velocity > 550) {
      Navigator.of(context).pop();
      return;
    }
    if (dragDy <= 0) return;
    _snapBackAnim = Tween<double>(begin: dragDy, end: 0).animate(
      CurvedAnimation(parent: _snapBackController, curve: Curves.easeOutCubic),
    );
    _snapBackController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      groupListenStateProvider.select((s) => s.value?.remoteActivitySeq ?? 0),
      (prev, next) {
        if (prev == null || next <= prev) return;
        final msg =
            ref.read(groupListenStateProvider).value?.remoteActivityMessage;
        if (msg != null && msg.trim().isNotEmpty) {
          _showRemoteActivity(msg);
        }
      },
    );
    final snap = ref.watch(playbackSnapshotProvider).value;
    final bookDetails = snap?.book;
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final sleepTimer =
        ref.watch(sleepTimerProvider).value ?? const SleepTimerState.off();

    if (snap == null || bookDetails == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Nothing playing right now.')),
      );
    }

    final book = bookDetails.book;
    final chapter = snap.currentChapter;
    final chapterDurationMs = (chapter?.durationMs ?? 0) > 0
        ? chapter!.durationMs
        : (snap.positionInChapterMs > 0 ? snap.positionInChapterMs : 1);
    final roundedChapterSec = (chapterDurationMs / 1000).round();
    final currentChapterPosMs = (_draggingChapterMs ?? snap.positionInChapterMs.toDouble())
        .clamp(0.0, chapterDurationMs.toDouble());
    final elapsedChapterSec =
        (currentChapterPosMs.round() ~/ 1000).clamp(0, roundedChapterSec);
    final remainingChapterSec =
        (roundedChapterSec - elapsedChapterSec).clamp(0, roundedChapterSec);
    final accent = Theme.of(context).colorScheme.primary;
    final groupListen =
        ref.watch(groupListenStateProvider).value ?? const GroupListenState();
    final remainingInBookMs =
        (snap.totalDurationMs - snap.globalPositionMs).clamp(0, 1 << 30);
    final adjustedRemainingInBookMs =
        (remainingInBookMs / snap.playbackSpeed).round();

    return ClipRect(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragUpdate: _onDismissDragUpdate,
        onVerticalDragEnd: _onDismissDragEnd,
        child: ValueListenableBuilder<double>(
          valueListenable: _dismissDragDy,
          builder: (context, dragDy, pageChild) {
            final dragCornerRadius = (dragDy / 40).clamp(0.0, 1.0) * 24;
            return Transform.translate(
              offset: Offset(0, dragDy),
              child: ClipRRect(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(dragCornerRadius),
                ),
                child: pageChild,
              ),
            );
          },
          child: Scaffold(
            backgroundColor: VellumPalette.bg,
            appBar: AppBar(
              backgroundColor: VellumPalette.bg,
              surfaceTintColor: Colors.transparent,
              leading: IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'NOW LISTENING',
                  style: vellumDisplayStyle.copyWith(
                    color: accent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.3,
                  ),
                ),
              ),
              actions: [
                IconButton(
                  tooltip: groupListen.isInRoom
                      ? 'Listening party (${groupListen.memberCount})'
                      : 'Listening party',
                  onPressed: () => showGroupListenSheet(context),
                  icon: Icon(
                    Icons.group_rounded,
                    color: groupListen.isInRoom ? accent : null,
                  ),
                ),
                IconButton(
                  tooltip: 'Add bookmark',
                  onPressed: chapter == null
                      ? null
                      : () => _addBookmark(context, book, chapter, snap),
                  icon: const Icon(Icons.bookmark_add_outlined),
                ),
                IconButton(
                  tooltip: 'Book details & bookmarks',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => BookDetailScreen(bookId: book.id),
                      ),
                    );
                  },
                  icon: const Icon(Icons.info_outline_rounded),
                ),
                IconButton(
                  tooltip: 'Chapters',
                  onPressed: () => _showChaptersSheet(context, bookDetails, snap),
                  icon: const Icon(Icons.format_list_numbered_rounded),
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scaled16 = MediaQuery.textScalerOf(context).scale(16);
                    final isCramped =
                        constraints.maxHeight < 520 || scaled16 > 22;
                    final cover = ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isCramped ? 200 : 348,
                      ),
                        child: BookCover(
                          book: book,
                          borderRadius: 18,
                          showShadow: true,
                        ),
                      );
                      final bodyColumn = Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
                            child: Column(
                              mainAxisSize: isCramped
                                  ? MainAxisSize.min
                                  : MainAxisSize.max,
                              children: [
                                if (!isCramped) const Spacer(flex: 1),
                                isCramped
                                    ? cover
                                    : Flexible(flex: 9, child: cover),
                                  SizedBox(height: isCramped ? 16 : 26),
                                  Text(
                                    book.displayTitle,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: vellumSerifStyle.copyWith(
                                      fontSize: 23,
                                      fontWeight: FontWeight.w600,
                                      height: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    book.creditLine,
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: VellumPalette.textSecondary,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  if (chapter != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: VellumPalette.surface,
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: VellumPalette.hairline,
                                        ),
                                      ),
                                      child: Text(
                                        formatChapterBadgeTitle(
                                          chapterIndex:
                                              snap.currentChapterIndex,
                                          rawTitle: chapter.title,
                                          totalChapters:
                                              bookDetails.chapters.length,
                                          bookTitle: book.displayTitle,
                                          rawAlbum: book.rawAlbum,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: VellumPalette.textSecondary,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 18),
                                  if (snap.errorMessage != null)
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 8),
                                      child: Text(
                                        snap.errorMessage!,
                                        style: const TextStyle(
                                          color: Colors.redAccent,
                                        ),
                                      ),
                                    ),
                                  Slider(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    value: currentChapterPosMs,
                                    min: 0,
                                    max: chapterDurationMs.toDouble(),
                                    semanticFormatterCallback: (v) =>
                                        '${formatDuration(v.round())} of ${formatDuration(chapterDurationMs)}',
                                    onChanged: (v) =>
                                        setState(() => _draggingChapterMs = v),
                                    onChangeEnd: (v) async {
                                      final timeline = snap.timeline;
                                      if (timeline != null) {
                                        final targetGlobal = timeline.toGlobalMs(
                                          snap.currentChapterIndex,
                                          v.round(),
                                        );
                                        await ref
                                            .read(audioHandlerProvider)
                                            .seekGlobal(targetGlobal);
                                      }
                                      if (mounted) {
                                        setState(
                                          () => _draggingChapterMs = null,
                                        );
                                      }
                                    },
                                  ),
                                  const SizedBox(height: 4),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    child: Row(
                                      children: [
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxWidth:
                                                ((constraints.maxWidth - 52) *
                                                        0.42)
                                                    .clamp(0.0, 200.0),
                                          ),
                                          child: _ToggleableTimeLabel(
                                            text: _showBookProgress
                                                ? 'Book ${(snap.progressFraction * 100).round()}%'
                                                : formatDuration(
                                                    elapsedChapterSec * 1000,
                                                  ),
                                            onTap: () => setState(
                                              () => _showBookProgress =
                                                  !_showBookProgress,
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                            ),
                                            child: IgnorePointer(
                                              child: AnimatedOpacity(
                                                opacity:
                                                    _activityVisible ? 1.0 : 0.0,
                                                duration: _activityVisible
                                                    ? Duration.zero
                                                    : const Duration(
                                                        milliseconds: 500,
                                                      ),
                                                curve: Curves.easeOut,
                                                child: Text(
                                                  _activityText ?? '',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: accent,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxWidth:
                                                ((constraints.maxWidth - 52) *
                                                        0.42)
                                                    .clamp(0.0, 200.0),
                                          ),
                                          child: _ToggleableTimeLabel(
                                            text: _showBookProgress
                                                ? formatHumanRemaining(
                                                    adjustedRemainingInBookMs,
                                                  )
                                                : '-${formatDuration(remainingChapterSec * 1000)}',
                                            onTap: () => setState(
                                              () => _showBookProgress =
                                                  !_showBookProgress,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 22),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Flexible(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: VellumPulseButton(
                                              tooltip: 'Previous chapter',
                                              horizontalNudge: -7.0,
                                              iconSize: 38,
                                              onTap: () => ref
                                                  .read(audioHandlerProvider)
                                                  .jumpToPreviousChapter(),
                                              child: const Icon(
                                                Icons.skip_previous_rounded,
                                              ),
                                            ),
                                          ),
                                        ),
                                        Flexible(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: SkipArrowButton(
                                              seconds: settings.skipBackSeconds,
                                              isForward: false,
                                              size: 46,
                                              fontSize: 13.5,
                                              onTap: () => ref
                                                  .read(audioHandlerProvider)
                                                  .skipBy(
                                                    -settings.skipBackSeconds,
                                                  ),
                                            ),
                                          ),
                                        ),
                                        PlayPauseButton(
                                          isPlaying: snap.isPlaying,
                                          isLoading: snap.isLoading,
                                          size: 76,
                                          iconSize: 42,
                                          onTap: () {
                                            final handler = ref.read(
                                              audioHandlerProvider,
                                            );
                                            snap.isPlaying
                                                ? handler.pause()
                                                : handler.play();
                                          },
                                        ),
                                        Flexible(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: SkipArrowButton(
                                              seconds:
                                                  settings.skipForwardSeconds,
                                              isForward: true,
                                              size: 46,
                                              fontSize: 13.5,
                                              onTap: () => ref
                                                  .read(audioHandlerProvider)
                                                  .skipBy(
                                                    settings.skipForwardSeconds,
                                                  ),
                                            ),
                                          ),
                                        ),
                                        Flexible(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: VellumPulseButton(
                                              tooltip: 'Next chapter',
                                              horizontalNudge: 7.0,
                                              iconSize: 38,
                                              onTap: () => ref
                                                  .read(audioHandlerProvider)
                                                  .jumpToNextChapter(),
                                              child: const Icon(
                                                Icons.skip_next_rounded,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isCramped)
                                    const SizedBox(height: 14)
                                  else
                                    const Spacer(flex: 1),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Align(
                                          alignment: Alignment.centerRight,
                                          child: _PlaybackSpeedPill(
                                            speed: snap.playbackSpeed,
                                            accent: accent,
                                            onTap: () => showPlaybackSpeedSheet(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 24),
                                      Expanded(
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: _SleepTimerPill(
                                            sleepTimer: sleepTimer,
                                            accent: accent,
                                            onTap: () => showSleepTimerSheet(
                                              context,
                                              hasChapter: chapter != null,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (!isCramped) const Spacer(flex: 1),
                                ],
                              ),
                            ),
                          ),
                        );
                        return isCramped
                            ? SingleChildScrollView(child: bodyColumn)
                            : bodyColumn;
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
        }

  Future<void> _addBookmark(
    BuildContext context,
    Book book,
    Chapter chapter,
    ActivePlaybackSnapshot snap,
  ) async {
    final note = await showBookmarkNoteDialog(
      context,
      chapterTitle: cleanChapterTitle(
        chapter.title,
        bookTitle: book.displayTitle,
        rawAlbum: book.rawAlbum,
      ),
      positionInChapterMs: snap.positionInChapterMs,
    );
    if (note != null && context.mounted) {
      await ref.read(libraryControllerProvider).addBookmark(
            bookId: book.id,
            chapterId: chapter.id,
            positionInChapterMs: snap.positionInChapterMs,
            globalPositionMs: snap.globalPositionMs,
            note: note,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bookmark saved'),
          ),
        );
      }
    }
  }

  void _showChaptersSheet(
    BuildContext context,
    BookWithDetails details,
    ActivePlaybackSnapshot snap,
  ) {
    final handler = ref.read(audioHandlerProvider);
    final accent = Theme.of(context).colorScheme.primary;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scrollController) => Column(
          children: [
            const SizedBox(height: 10),
            const VellumSheetHandle(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Chapters (${details.chapters.length})',
                style: vellumDisplayStyle.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Divider(height: 1, color: VellumPalette.hairline),
            Expanded(
              child: Consumer(
                builder: (context, sheetRef, _) {
                  final liveSnap =
                      sheetRef.watch(playbackSnapshotProvider).value ?? snap;
                  final activeChapterIdx = liveSnap.currentChapterIndex;
                  return ListView.separated(
                    controller: scrollController,
                    itemCount: details.chapters.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: VellumPalette.hairline),
                    itemBuilder: (_, index) {
                      final ch = details.chapters[index];
                      final isCurrent = index == activeChapterIdx;
                      return ListTile(
                        leading: Text(
                          '${index + 1}'.padLeft(2, '0'),
                          style: vellumTabularStyle.copyWith(
                            color: isCurrent ? accent : VellumPalette.textMuted,
                          ),
                        ),
                        title: Text(
                          cleanChapterTitle(
                            ch.title,
                            bookTitle: details.book.displayTitle,
                            rawAlbum: details.book.rawAlbum,
                          ),
                          style: TextStyle(
                            color:
                                isCurrent ? accent : VellumPalette.textPrimary,
                            fontWeight:
                                isCurrent ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                        trailing: Text(
                          ch.durationMs > 0
                              ? formatDuration(ch.durationMs)
                              : '',
                          style: vellumTabularStyle.copyWith(
                            color: VellumPalette.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          handler.jumpToChapter(index, autoPlay: true);
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleableTimeLabel extends StatelessWidget {
  const _ToggleableTimeLabel({
    required this.text,
    required this.onTap,
  });

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return VellumNoSplashInkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: vellumTabularStyle.copyWith(
            color: VellumPalette.textSecondary,
            fontSize: 12.5,
          ),
        ),
      ),
    );
  }
}

class _PlaybackSpeedPill extends StatelessWidget {
  const _PlaybackSpeedPill({
    required this.speed,
    required this.accent,
    required this.onTap,
  });

  final double speed;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final normalized = normalizePlaybackSpeed(speed);
    return _NowPlayingUtilityPill(
      tooltip: 'Playback speed',
      icon: Icons.speed_rounded,
      label: formatPlaybackSpeed(normalized),
      isActive: normalized != 1.0,
      accent: accent,
      onTap: onTap,
    );
  }
}

class _SleepTimerPill extends StatelessWidget {
  const _SleepTimerPill({
    required this.sleepTimer,
    required this.accent,
    required this.onTap,
  });

  final SleepTimerState sleepTimer;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = !sleepTimer.isActive
        ? 'Sleep'
        : sleepTimer.mode == SleepTimerMode.endOfChapter
            ? 'Chapter'
            : formatDuration(sleepTimer.remaining.inMilliseconds);

    return _NowPlayingUtilityPill(
      tooltip: sleepTimer.isActive ? 'Sleep timer active' : 'Sleep timer',
      icon: sleepTimer.isActive
          ? Icons.bedtime_rounded
          : Icons.bedtime_outlined,
      label: label,
      isActive: sleepTimer.isActive,
      accent: accent,
      onTap: onTap,
    );
  }
}

class _NowPlayingUtilityPill extends StatelessWidget {
  const _NowPlayingUtilityPill({
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.isActive,
    required this.accent,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final String label;
  final bool isActive;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = isActive ? accent : VellumPalette.textSecondary;

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Tooltip(
        message: tooltip,
        child: VellumNoSplashInkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: isActive
                  ? accent.withValues(alpha: 0.14)
                  : VellumPalette.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isActive
                    ? accent.withValues(alpha: 0.45)
                    : VellumPalette.hairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 6),
                _FixedDigitText(
                  label,
                  style: vellumTabularStyle.copyWith(
                    color: fg,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Renders text with fixed-width numeric digit cells so countdowns like
/// `14:59 -> 14:58` never jitter in fonts without OpenType `tnum` tables.
class _FixedDigitText extends StatelessWidget {
  const _FixedDigitText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  static final RegExp _digitPattern = RegExp(r'[0-9]');

  double _maxDigitWidth(TextScaler textScaler) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    );
    var maxWidth = 0.0;
    try {
      for (var d = 0; d <= 9; d++) {
        painter
          ..text = TextSpan(text: '$d', style: style)
          ..layout();
        if (painter.width > maxWidth) maxWidth = painter.width;
      }
    } finally {
      painter.dispose();
    }
    return maxWidth;
  }

  @override
  Widget build(BuildContext context) {
    if (!_digitPattern.hasMatch(text)) {
      return Text(text, style: style);
    }

    final digitWidth = _maxDigitWidth(MediaQuery.textScalerOf(context));
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final rune in text.runes)
            SizedBox(
              width: rune >= 0x30 && rune <= 0x39 ? digitWidth : null,
              child: Text(
                String.fromCharCode(rune),
                textAlign: TextAlign.center,
                softWrap: false,
                style: style,
              ),
            ),
        ],
      ),
    );
  }
}
