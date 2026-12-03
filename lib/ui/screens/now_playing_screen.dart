import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import '../../features/player/vellum_audio_handler.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/bookmark_sheet.dart';
import '../widgets/play_pause_button.dart';
import '../widgets/skip_arrow_icon.dart';
import 'book_detail_screen.dart';

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  double? _draggingChapterMs;
  bool _showBookProgress = false;

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(playbackSnapshotProvider).value;
    final bookDetails = snap?.book;
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();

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
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'NOW LISTENING',
          style: TextStyle(
            color: accent,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.3,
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
            tooltip: 'Chapters',
            onPressed: () => _showChaptersSheet(context, bookDetails, snap),
            icon: const Icon(Icons.format_list_numbered_rounded),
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
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
              child: Column(
                children: [
                  const Spacer(flex: 1),
                  Flexible(
                    flex: 6,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: BookCover(
                        book: book,
                        borderRadius: 18,
                        showShadow: true,
                      ),
                    ),
                  ),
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
                        border: Border.all(color: VellumPalette.hairline),
                      ),
                      child: Text(
                        formatChapterBadgeTitle(
                          chapterIndex: snap.currentChapterIndex,
                          rawTitle: chapter.title,
                          totalChapters: bookDetails.chapters.length,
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
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        snap.errorMessage!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  Slider(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    value: currentChapterPosMs,
                    min: 0,
                    max: chapterDurationMs.toDouble(),
                    onChanged: (v) => setState(() => _draggingChapterMs = v),
                    onChangeEnd: (v) async {
                      setState(() => _draggingChapterMs = null);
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
                    },
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _ToggleableTimeLabel(
                          text: _showBookProgress
                              ? 'Book ${(snap.progressFraction * 100).round()}%'
                              : formatDuration(elapsedChapterSec * 1000),
                          onTap: () => setState(
                            () => _showBookProgress = !_showBookProgress,
                          ),
                        ),
                        _ToggleableTimeLabel(
                          text: _showBookProgress
                              ? formatHumanRemaining(remainingInBookMs)
                              : '-${formatDuration(remainingChapterSec * 1000)}',
                          onTap: () => setState(
                            () => _showBookProgress = !_showBookProgress,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _ChapterSkipButton(
                          tooltip: 'Previous chapter',
                          icon: Icons.skip_previous_rounded,
                          isForward: false,
                          onTap: () => ref
                              .read(audioHandlerProvider)
                              .jumpToPreviousChapter(),
                        ),
                        SkipArrowButton(
                          seconds: settings.skipBackSeconds,
                          isForward: false,
                          size: 46,
                          fontSize: 13.5,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 46,
                            minHeight: 48,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          onTap: () => ref
                              .read(audioHandlerProvider)
                              .skipBy(-settings.skipBackSeconds),
                        ),
                        PlayPauseButton(
                          isPlaying: snap.isPlaying,
                          isLoading: snap.isLoading,
                          size: 76,
                          iconSize: 42,
                          onTap: () {
                            final handler = ref.read(audioHandlerProvider);
                            snap.isPlaying ? handler.pause() : handler.play();
                          },
                        ),
                        SkipArrowButton(
                          seconds: settings.skipForwardSeconds,
                          isForward: true,
                          size: 46,
                          fontSize: 13.5,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 46,
                            minHeight: 48,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          onTap: () => ref
                              .read(audioHandlerProvider)
                              .skipBy(settings.skipForwardSeconds),
                        ),
                        _ChapterSkipButton(
                          tooltip: 'Next chapter',
                          icon: Icons.skip_next_rounded,
                          isForward: true,
                          onTap: () => ref
                              .read(audioHandlerProvider)
                              .jumpToNextChapter(),
                        ),
                      ],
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
    if (note != null) {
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
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: VellumPalette.hairline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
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
              child: ListView.separated(
                controller: scrollController,
                itemCount: details.chapters.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, color: VellumPalette.hairline),
                itemBuilder: (_, index) {
                  final ch = details.chapters[index];
                  final isCurrent = index == snap.currentChapterIndex;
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
                        color: isCurrent ? accent : VellumPalette.textPrimary,
                        fontWeight:
                            isCurrent ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    trailing: Text(
                      ch.durationMs > 0 ? formatDuration(ch.durationMs) : '',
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
    return InkWell(
      splashFactory: NoSplash.splashFactory,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Text(
          text,
          style: vellumTabularStyle.copyWith(
            color: VellumPalette.textSecondary,
            fontSize: 12.5,
          ),
        ),
      ),
    );
  }
}

class _ChapterSkipButton extends StatefulWidget {
  const _ChapterSkipButton({
    required this.tooltip,
    required this.icon,
    required this.isForward,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool isForward;
  final VoidCallback onTap;

  @override
  State<_ChapterSkipButton> createState() => _ChapterSkipButtonState();
}

class _ChapterSkipButtonState extends State<_ChapterSkipButton>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  AnimationController get _anim => _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 350),
      );

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = _anim;
    return IconButton(
      tooltip: widget.tooltip,
      iconSize: 38,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 38, minHeight: 48),
      style: noOverlayIconButtonStyle(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () {
        anim.forward(from: 0);
        widget.onTap();
      },
      icon: AnimatedBuilder(
        animation: anim,
        builder: (context, child) {
          final pulse = doubleBezierPulse(anim.value);
          final dx = (widget.isForward ? 1.0 : -1.0) * 7.0 * pulse;
          final scale = 1.0 + 0.14 * pulse;
          return Transform.translate(
            offset: Offset(dx, 0),
            child: Transform.scale(scale: scale, child: child),
          );
        },
        child: Icon(widget.icon),
      ),
    );
  }
}
