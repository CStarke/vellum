import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import '../../features/player/sleep_timer.dart';
import '../../features/player/vellum_audio_handler.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/bookmark_sheet.dart';
import '../widgets/play_pause_button.dart';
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
    _dismissDragDy.dispose();
    _snapBackController.dispose();
    super.dispose();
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
    final remainingInBookMs =
        (snap.totalDurationMs - snap.globalPositionMs).clamp(0, 1 << 30);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ValueListenableBuilder<double>(
          valueListenable: _dismissDragDy,
          builder: (context, dragDy, appBarChild) {
            final dragFade = (1.0 - dragDy / 140).clamp(0.0, 1.0);
            return Opacity(opacity: dragFade, child: appBarChild);
          },
          child: AppBar(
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
                tooltip: 'Add bookmark',
                onPressed: chapter == null
                    ? null
                    : () => _addBookmark(context, book, chapter, snap),
                icon: const Icon(Icons.bookmark_add_outlined),
              ),
              IconButton(
                tooltip:
                    sleepTimer.isActive ? 'Sleep timer active' : 'Sleep timer',
                onPressed: () => showSleepTimerSheet(
                  context,
                  hasChapter: chapter != null,
                ),
                icon: Icon(
                  sleepTimer.isActive
                      ? Icons.bedtime_rounded
                      : Icons.bedtime_outlined,
                  color: sleepTimer.isActive ? accent : null,
                ),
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
        ),
      ),
      body: ClipRect(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragUpdate: _onDismissDragUpdate,
          onVerticalDragEnd: _onDismissDragEnd,
          child: ValueListenableBuilder<double>(
            valueListenable: _dismissDragDy,
            builder: (context, dragDy, bodyChild) {
              final dragCornerRadius = (dragDy / 40).clamp(0.0, 1.0) * 24;
              return Transform.translate(
                offset: Offset(0, dragDy),
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(dragCornerRadius),
                  ),
                  child: bodyChild,
                ),
              );
            },
            child: ColoredBox(
              color: VellumPalette.bg,
              child: SafeArea(
                top: false,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scaled16 = MediaQuery.textScalerOf(context).scale(16);
                    final isCramped =
                        constraints.maxHeight < 520 || scaled16 > 22;
                    final cover = ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isCramped ? 200 : 280,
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
                                    : Flexible(flex: 6, child: cover),
                                  if (isCramped)
                                    const SizedBox(height: 16)
                                  else
                                    const Spacer(flex: 1),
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
                                  const SizedBox(height: 8),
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
                                        Flexible(
                                          fit: FlexFit.loose,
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
                                          child: Center(
                                            child: AnimatedSwitcher(
                                              duration: const Duration(
                                                milliseconds: 180,
                                              ),
                                              child: sleepTimer.isActive
                                                  ? VellumNoSplashInkWell(
                                                      key: ValueKey(
                                                        sleepTimer.mode,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        16,
                                                      ),
                                                      onTap: () =>
                                                          showSleepTimerSheet(
                                                        context,
                                                        hasChapter:
                                                            chapter != null,
                                                      ),
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 6,
                                                          vertical: 4,
                                                        ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons
                                                                  .bedtime_rounded,
                                                              size: 13,
                                                              color: accent,
                                                            ),
                                                            const SizedBox(
                                                              width: 5,
                                                            ),
                                                            Flexible(
                                                              child: Text(
                                                                sleepTimer.mode ==
                                                                        SleepTimerMode
                                                                            .endOfChapter
                                                                    ? 'End of chapter'
                                                                    : formatDuration(
                                                                        sleepTimer
                                                                            .remaining
                                                                            .inMilliseconds,
                                                                      ),
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: vellumTabularStyle
                                                                    .copyWith(
                                                                  color: accent,
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    )
                                                  : const SizedBox.shrink(),
                                            ),
                                          ),
                                        ),
                                        Flexible(
                                          fit: FlexFit.loose,
                                          child: _ToggleableTimeLabel(
                                            text: _showBookProgress
                                                ? formatHumanRemaining(
                                                    remainingInBookMs,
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
