import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/mini_player_bar.dart';
import 'book_detail_screen.dart';
import 'settings_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _searching = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final booksAsync = ref.watch(booksProvider);
    final rootsAsync = ref.watch(libraryRootsProvider);
    final scanStatus = ref.watch(scanStatusProvider);
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final viewMode = settings.libraryViewMode;
    final accent = Theme.of(context).colorScheme.primary;
    final hasMiniPlayer =
        ref.watch(playbackSnapshotProvider).value?.book != null;
    final listBottomPadding = hasMiniPlayer ? 104.0 : 28.0;

    return Scaffold(
      extendBody: true,
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                style: const TextStyle(color: VellumPalette.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Search titles, authors, narrators...',
                  hintStyle: TextStyle(color: VellumPalette.textMuted),
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              )
            : Text(
                'Vellum',
                style: vellumDisplayStyle.copyWith(
                  fontSize: 27,
                  fontWeight: FontWeight.w700,
                ),
              ),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search library',
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) _query = '';
              });
            },
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
          ),
          IconButton(
            tooltip: viewMode == 'grid' ? 'Switch to list' : 'Switch to grid',
            onPressed: () {
              final next = viewMode == 'grid' ? 'list' : 'grid';
              ref.read(settingsProvider.notifier).updateSettings(
                    settings.copyWith(libraryViewMode: next),
                  );
            },
            icon: Icon(
              viewMode == 'grid'
                  ? Icons.view_agenda_outlined
                  : Icons.grid_view_rounded,
            ),
          ),
          IconButton(
            tooltip: 'Rescan library',
            onPressed: scanStatus.isScanning
                ? null
                : () => ref.read(libraryControllerProvider).rescanAll(),
            icon: scanStatus.isScanning
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: accent,
                    ),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SettingsScreen(),
                ),
              );
            },
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (scanStatus.isScanning || scanStatus.error != null)
            _ScanBanner(status: scanStatus),
          Expanded(
            child: booksAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Could not load library: $err'),
                ),
              ),
              data: (allBooks) {
                final roots = rootsAsync.value ?? const [];
                if (allBooks.isEmpty) {
                  return _EmptyLibraryView(
                    hasFolders: roots.isNotEmpty,
                    onPickFolder: () => ref
                        .read(libraryControllerProvider)
                        .pickAndAddLibraryFolder(),
                    onRescan: () =>
                        ref.read(libraryControllerProvider).rescanAll(),
                  );
                }

                final filtered = _query.isEmpty
                    ? allBooks
                    : allBooks.where((b) {
                        final hay = [
                          b.book.displayTitle,
                          b.book.rawAlbum,
                          b.book.author ?? '',
                          b.book.narrator ?? '',
                          b.book.seriesName ?? '',
                        ].join(' ').toLowerCase();
                        return hay.contains(_query);
                      }).toList();

                return CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
                        child: Row(
                          children: [
                            Text(
                              _query.isEmpty
                                  ? 'LIBRARY (${filtered.length})'
                                  : 'RESULTS (${filtered.length})',
                              style: const TextStyle(
                                color: VellumPalette.textMuted,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.3,
                              ),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () => ref
                                  .read(libraryControllerProvider)
                                  .pickAndAddLibraryFolder(),
                              icon: const Icon(Icons.create_new_folder_outlined,
                                  size: 16),
                              label: const Text('Add Folder'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (filtered.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Text(
                            'No matching audiobooks.',
                            style: TextStyle(color: VellumPalette.textSecondary),
                          ),
                        ),
                      )
                    else if (viewMode == 'grid')
                      SliverPadding(
                        padding:
                            EdgeInsets.fromLTRB(16, 0, 16, listBottomPadding),
                        sliver: SliverGrid(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 200,
                            mainAxisSpacing: 18,
                            crossAxisSpacing: 16,
                            childAspectRatio: 0.68,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _BookGridCard(
                              details: filtered[index],
                              onTap: () => _openBook(context, filtered[index]),
                            ),
                            childCount: filtered.length,
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding:
                            EdgeInsets.fromLTRB(16, 0, 16, listBottomPadding),
                        sliver: SliverList.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) => _BookListTile(
                            details: filtered[index],
                            onTap: () => _openBook(context, filtered[index]),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: const MiniPlayerBar(),
    );
  }

  void _openBook(BuildContext context, BookWithDetails details) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BookDetailScreen(bookId: details.book.id),
      ),
    );
  }
}

class _ScanBanner extends StatelessWidget {
  const _ScanBanner({required this.status});

  final ScanStatus status;

  @override
  Widget build(BuildContext context) {
    final isError = status.error != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: isError
          ? const Color(0xFF3A1E1B)
          : VellumPalette.surfaceElevated,
      child: Row(
        children: [
          if (status.isScanning)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          Expanded(
            child: Text(
              isError
                  ? status.error!
                  : 'Scanning: ${status.currentLabel} (${status.booksFound} found)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: VellumPalette.textSecondary,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLibraryView extends StatelessWidget {
  const _EmptyLibraryView({
    required this.hasFolders,
    required this.onPickFolder,
    required this.onRescan,
  });

  final bool hasFolders;
  final VoidCallback onPickFolder;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: VellumPalette.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: VellumPalette.hairline),
                ),
                child: Icon(
                  Icons.menu_book_rounded,
                  size: 34,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                hasFolders
                    ? 'No audiobooks found yet'
                    : 'Your shelf is waiting',
                textAlign: TextAlign.center,
                style: vellumDisplayStyle.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Point Vellum at a folder containing multi-chapter audio files (.mp3, .m4a, .flac, .ogg, .opus), .m4b books, or .cue sheets. Your files stay untouched.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: VellumPalette.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: onPickFolder,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Choose Audiobook Folder'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                ),
              ),
              if (hasFolders) ...[
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: onRescan,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Rescan Added Folders'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BookGridCard extends StatelessWidget {
  const _BookGridCard({required this.details, required this.onTap});

  final BookWithDetails details;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final progress = details.progressFraction;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              BookCover(book: details.book, borderRadius: 12),
              if (details.book.seriesIndex != null)
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: VellumPalette.bg.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: VellumPalette.hairline),
                    ),
                    child: Text(
                      details.book.seriesName != null
                          ? '${details.book.seriesName} #${details.book.seriesIndex}'
                          : '#${details.book.seriesIndex}',
                      style: const TextStyle(
                        color: VellumPalette.textPrimary,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              if (progress > 0)
                Positioned(
                  left: 1,
                  right: 1,
                  bottom: 1,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(11),
                    ),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3.5,
                      backgroundColor: Colors.black54,
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            details.book.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: vellumSerifStyle.copyWith(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            details.book.creditLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: VellumPalette.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _BookListTile extends StatelessWidget {
  const _BookListTile({required this.details, required this.onTap});

  final BookWithDetails details;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final progress = details.progressFraction;

    return Container(
      decoration: BoxDecoration(
        color: VellumPalette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: VellumPalette.hairline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 58,
                height: 58,
                child: BookCover(book: details.book, borderRadius: 9),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      details.book.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: vellumSerifStyle.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${details.book.creditLine} • ${details.chapters.length} ch',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VellumPalette.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    if (progress > 0) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          backgroundColor: VellumPalette.hairline,
                          valueColor: AlwaysStoppedAnimation<Color>(accent),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                details.effectiveTotalDurationMs > 0
                    ? formatHumanRemaining(details.remainingMs)
                    : '',
                style: vellumTabularStyle.copyWith(
                  color: VellumPalette.textMuted,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
