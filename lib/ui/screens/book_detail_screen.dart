import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/batch_edit_books_dialog.dart';
import '../widgets/book_cover.dart';
import '../widgets/bookmark_sheet.dart';
import '../widgets/mini_player_bar.dart';
import 'now_playing_screen.dart';

class BookDetailScreen extends ConsumerStatefulWidget {
  const BookDetailScreen({super.key, required this.bookId});

  final String bookId;

  @override
  ConsumerState<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends ConsumerState<BookDetailScreen> {
  bool _openingPlayer = false;

  @override
  Widget build(BuildContext context) {
    final booksAsync = ref.watch(booksProvider);
    final details = booksAsync.value
        ?.where((b) => b.book.id == widget.bookId)
        .firstOrNull;

    if (details == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: booksAsync.isLoading
              ? const CircularProgressIndicator()
              : Text(
                  booksAsync.hasError
                      ? 'Could not load book: ${booksAsync.error}'
                      : 'Book not found.',
                ),
        ),
      );
    }

    final playbackInfo = ref.watch(
      playbackSnapshotProvider.select(
        (s) => (
          activeBookId: s.value?.book?.book.id,
          activeChapterId: s.value?.currentChapter?.id,
        ),
      ),
    );
    final isActiveBook = playbackInfo.activeBookId == details.book.id;
    final hasMiniPlayer = playbackInfo.activeBookId != null;
    final listBottomPadding = hasMiniPlayer ? 104.0 : 32.0;
    final currentChapterId = isActiveBook
        ? playbackInfo.activeChapterId
        : details.playbackState?.currentChapterId;
    final accent = Theme.of(context).colorScheme.primary;
    final headerColor = Color.alphaBlend(
      accent.withValues(alpha: 0.11),
      VellumPalette.surfaceElevated,
    );
    final hasProgress = (details.playbackState?.globalPositionMs ?? 0) > 0;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        extendBody: true,
        appBar: AppBar(
          backgroundColor: headerColor,
          surfaceTintColor: Colors.transparent,
          actions: [
            IconButton(
              tooltip: 'Edit info',
              onPressed: () => _showEditMetadataDialog(context, details.book),
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ),
        body: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(
              child: ColoredBox(
                color: headerColor,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 120,
                          height: 120,
                          child: BookCover(
                            book: details.book,
                            borderRadius: 14,
                            showShadow: true,
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (details.book.seriesIndex != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: VellumPalette.surfaceElevated,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: VellumPalette.hairline,
                                      ),
                                    ),
                                    child: Text(
                                      (details.book.seriesName?.trim().isNotEmpty ==
                                              true)
                                          ? '${details.book.seriesName!.trim()} • Book ${details.book.seriesIndex}'
                                          : 'Book ${details.book.seriesIndex}',
                                      style: TextStyle(
                                        color: accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              Text(
                                details.book.displayTitle,
                                style: vellumSerifStyle.copyWith(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                details.book.creditLine,
                                style: const TextStyle(
                                  color: VellumPalette.textSecondary,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '${details.chapters.length} chapters • ${formatDuration(details.effectiveTotalDurationMs)}',
                                style: vellumTabularStyle.copyWith(
                                  color: VellumPalette.textMuted,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => _playBook(context, details),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(
                              hasProgress ? 'Continue Listening' : 'Play Book',
                            ),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                          ),
                        ),
                        if (hasProgress) ...[
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: () => _playBook(
                              context,
                              details,
                              startGlobalMs: 0,
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              side: BorderSide(
                                color: accent.withValues(alpha: 0.35),
                              ),
                            ),
                            child: const Text('Restart'),
                          ),
                        ],
                      ],
                    ),
                    if (hasProgress) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${(details.progressFraction * 100).round()}% complete',
                            style: vellumTabularStyle.copyWith(
                              color: VellumPalette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            formatHumanRemaining(details.remainingMs),
                            style: vellumTabularStyle.copyWith(
                              color: VellumPalette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: details.progressFraction,
                          minHeight: 4,
                          backgroundColor: Colors.black.withValues(alpha: 0.28),
                          valueColor: AlwaysStoppedAnimation<Color>(accent),
                        ),
                      ),
                    ],
                  ],
                ),
                ),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _TabHeaderDelegate(
                headerColor: headerColor,
                chapterCount: details.chapters.length,
                bookmarkCount: details.bookmarks.length,
                tabBar: TabBar(
                  indicatorColor: accent,
                  indicatorSize: TabBarIndicatorSize.label,
                  dividerColor: Colors.transparent,
                  dividerHeight: 0,
                  splashFactory: NoSplash.splashFactory,
                  overlayColor: vellumNoOverlay,
                  labelColor: VellumPalette.textPrimary,
                  unselectedLabelColor: VellumPalette.textSecondary,
                  tabs: [
                    Tab(text: 'Chapters • ${details.chapters.length}'),
                    Tab(text: 'Bookmarks • ${details.bookmarks.length}'),
                  ],
                ),
              ),
            ),
          ],
          body: TabBarView(
            children: [
              ListView.separated(
                padding: EdgeInsets.fromLTRB(16, 12, 16, listBottomPadding),
                itemCount: details.chapters.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, color: VellumPalette.hairline),
                itemBuilder: (context, index) {
                  final ch = details.chapters[index];
                  final isCurrent = ch.id == currentChapterId;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    leading: Text(
                      '${index + 1}'.padLeft(2, '0'),
                      style: vellumTabularStyle.copyWith(
                        color: isCurrent ? accent : VellumPalette.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    title: Text(
                      cleanChapterTitle(
                        ch.title,
                        bookTitle: details.book.displayTitle,
                        rawAlbum: details.book.rawAlbum,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isCurrent ? accent : VellumPalette.textPrimary,
                        fontWeight:
                            isCurrent ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    trailing: Text(
                      ch.durationMs > 0 ? formatDuration(ch.durationMs) : '--:--',
                      style: vellumTabularStyle.copyWith(
                        color: VellumPalette.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                    onTap: () => _openInPlayer(context, () async {
                      final handler = ref.read(audioHandlerProvider);
                      if (!isActiveBook) {
                        await ref
                            .read(libraryControllerProvider)
                            .openAndPlayBook(details, autoPlay: false);
                      }
                      await handler.jumpToChapter(index, autoPlay: true);
                    }),
                  );
                },
              ),
              if (details.bookmarks.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text.rich(
                      TextSpan(
                        text: 'No bookmarks yet.\nTap ',
                        children: [
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 2),
                              child: Icon(
                                Icons.bookmark_add_outlined,
                                size: 17,
                                color: VellumPalette.textSecondary,
                              ),
                            ),
                          ),
                          TextSpan(
                            text:
                                ' on the player screen to save a spot.',
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: VellumPalette.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ),
                )
              else
                ListView.separated(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, listBottomPadding),
                  itemCount: details.bookmarks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final bm = details.bookmarks[index];
                    final ch = details.chapters.isEmpty
                        ? null
                        : details.chapters.firstWhere(
                            (c) => c.id == bm.chapterId,
                            orElse: () => details.chapters.first,
                          );
                    final chTitle = ch != null
                        ? cleanChapterTitle(
                            ch.title,
                            bookTitle: details.book.displayTitle,
                            rawAlbum: details.book.rawAlbum,
                          )
                        : 'Chapter';
                    return Container(
                      decoration: BoxDecoration(
                        color: VellumPalette.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: VellumPalette.hairline),
                      ),
                      child: ListTile(
                        title: Text(
                          bm.note.isEmpty ? 'Bookmark' : bm.note,
                          style: const TextStyle(
                            color: VellumPalette.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '$chTitle • ${formatDuration(bm.positionInChapterMs)}  •  ${formatTimestampDate(bm.createdAtMs)}',
                            style: vellumTabularStyle.copyWith(
                              color: VellumPalette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        onTap: () => _playBook(
                          context,
                          details,
                          startGlobalMs: bm.globalPositionMs,
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) async {
                            if (action == 'edit') {
                              final updated = await showBookmarkNoteDialog(
                                context,
                                chapterTitle: chTitle,
                                positionInChapterMs: bm.positionInChapterMs,
                                initialNote: bm.note,
                                isEditing: true,
                              );
                              if (updated != null && context.mounted) {
                                await ref
                                    .read(libraryControllerProvider)
                                    .updateBookmarkNote(bm.id, updated);
                              }
                            } else if (action == 'delete') {
                              await ref
                                  .read(libraryControllerProvider)
                                  .deleteBookmark(bm.id);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit note')),
                            PopupMenuItem(value: 'delete', child: Text('Delete')),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
        bottomNavigationBar: const MiniPlayerBar(),
      ),
    );
  }

  Future<void> _openInPlayer(
    BuildContext context,
    Future<void> Function() preparePlayback,
  ) async {
    if (_openingPlayer) return;
    _openingPlayer = true;
    try {
      await preparePlayback();
      if (context.mounted) {
        openNowPlayingScreen(context);
      }
    } finally {
      if (mounted) _openingPlayer = false;
    }
  }

  Future<void> _playBook(
    BuildContext context,
    BookWithDetails details, {
    int? startGlobalMs,
  }) =>
      _openInPlayer(
        context,
        () => ref.read(libraryControllerProvider).openAndPlayBook(
              details,
              autoPlay: true,
              startGlobalMs: startGlobalMs,
            ),
      );

  Future<void> _showEditMetadataDialog(
    BuildContext context,
    Book book,
  ) async {
    final result = await showDialog<_MetadataEditResult>(
      context: context,
      builder: (_) => _EditBookMetadataDialog(
        book: book,
        onPickCover: () =>
            ref.read(libraryControllerProvider).pickCoverImage(),
      ),
    );
    if (result == null || !context.mounted) return;
    final controller = ref.read(libraryControllerProvider);
    if (result.resetToTags) {
      await controller.resetBookMetadata(book);
    } else {
      await controller.updateBookMetadata(
        book: book,
        displayTitle: result.displayTitle,
        author: result.author,
        narrator: result.narrator,
        seriesName: result.seriesName,
        seriesIndex: result.seriesIndex,
        coverPath: result.coverPath,
      );
    }
  }
}

class _MetadataEditResult {
  const _MetadataEditResult({
    this.displayTitle = '',
    this.author,
    this.narrator,
    this.seriesName,
    this.seriesIndex,
    this.coverPath,
    this.resetToTags = false,
  });

  final String displayTitle;
  final String? author;
  final String? narrator;
  final String? seriesName;
  final String? seriesIndex;
  final String? coverPath;
  final bool resetToTags;
}

class _EditBookMetadataDialog extends StatefulWidget {
  const _EditBookMetadataDialog({
    required this.book,
    required this.onPickCover,
  });

  final Book book;
  final Future<String?> Function() onPickCover;

  @override
  State<_EditBookMetadataDialog> createState() =>
      _EditBookMetadataDialogState();
}

class _EditBookMetadataDialogState extends State<_EditBookMetadataDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _authorController;
  late final TextEditingController _narratorController;
  late final TextEditingController _seriesNameController;
  late final TextEditingController _seriesIndexController;
  late String? _coverPath;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.book.displayTitle);
    _authorController = TextEditingController(text: widget.book.author ?? '');
    _narratorController =
        TextEditingController(text: widget.book.narrator ?? '');
    _seriesNameController =
        TextEditingController(text: widget.book.seriesName ?? '');
    _seriesIndexController =
        TextEditingController(text: widget.book.seriesIndex ?? '');
    _coverPath = widget.book.coverPath;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _authorController.dispose();
    _narratorController.dispose();
    _seriesNameController.dispose();
    _seriesIndexController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        'Edit Book Info',
        style: vellumDisplayStyle.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(labelText: 'Title'),
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _authorController,
              decoration: const InputDecoration(labelText: 'Author'),
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _narratorController,
              decoration: const InputDecoration(labelText: 'Narrator'),
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _seriesNameController,
                    decoration: const InputDecoration(labelText: 'Series'),
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _seriesIndexController,
                    decoration: const InputDecoration(labelText: 'Book #'),
                    textInputAction: TextInputAction.done,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            VellumCoverPickerRow(
              coverPath: _coverPath,
              onPick: () async {
                final picked = await widget.onPickCover();
                if (picked != null && mounted) {
                  setState(() => _coverPath = picked);
                }
              },
              onClear: () => setState(() => _coverPath = null),
            ),
          ],
        ),
      ),
      actions: [
        VellumEditDialogActions(
          onReset: () => Navigator.of(context).pop(
            const _MetadataEditResult(resetToTags: true),
          ),
          onCancel: () => Navigator.of(context).pop(),
          onSave: () => Navigator.of(context).pop(
            _MetadataEditResult(
              displayTitle: _titleController.text,
              author: _authorController.text,
              narrator: _narratorController.text,
              seriesName: _seriesNameController.text,
              seriesIndex: _seriesIndexController.text,
              coverPath: _coverPath,
            ),
          ),
        ),
      ],
    );
  }
}

class _TabHeaderDelegate extends SliverPersistentHeaderDelegate {
  _TabHeaderDelegate({
    required this.tabBar,
    required this.headerColor,
    required this.chapterCount,
    required this.bookmarkCount,
  });

  final TabBar tabBar;
  final Color headerColor;
  final int chapterCount;
  final int bookmarkCount;

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(
      color: VellumPalette.bg,
      child: Container(
        decoration: BoxDecoration(
          color: headerColor,
          borderRadius: const BorderRadius.vertical(
            bottom: Radius.circular(22),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: tabBar,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TabHeaderDelegate oldDelegate) {
    return oldDelegate.headerColor != headerColor ||
        oldDelegate.chapterCount != chapterCount ||
        oldDelegate.bookmarkCount != bookmarkCount;
  }
}
