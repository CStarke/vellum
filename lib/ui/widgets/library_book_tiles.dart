import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../theme/vellum_theme.dart';
import 'book_cover.dart';

class BookGridCard extends StatelessWidget {
  const BookGridCard({
    super.key,
    required this.details,
    required this.onTap,
    this.onLongPress,
    this.selectionOrder,
    this.isSelectionMode = false,
    this.coverKey,
    this.hideCover = false,
    this.fadeCoverWithChrome = false,
    this.chromeOpacity = 1.0,
    this.showSeriesBadge = false,
    this.compact = false,
  });

  final BookWithDetails details;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final int? selectionOrder;
  final bool isSelectionMode;
  final Key? coverKey;
  final bool hideCover;
  final bool fadeCoverWithChrome;
  final double chromeOpacity;
  final bool showSeriesBadge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final accent = colorScheme.primary;
    final progress = details.progressFraction;
    final isSelected = selectionOrder != null;
    final radius = compact ? 10.0 : 12.0;
    final badgeInset = compact ? 6.0 : 8.0;

    return VellumNoSplashInkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              Opacity(
                opacity: hideCover
                    ? 0.0
                    : (fadeCoverWithChrome ? chromeOpacity : 1.0),
                child: KeyedSubtree(
                  key: coverKey,
                  child: BookCover(book: details.book, borderRadius: radius),
                ),
              ),
              if (isSelected)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius),
                      color: accent.withValues(alpha: 0.16),
                      border: Border.all(color: accent, width: 2.5),
                    ),
                  ),
                ),
              if (showSeriesBadge && details.book.seriesIndex != null)
                Positioned(
                  top: badgeInset,
                  left: badgeInset,
                  child: Opacity(
                    opacity: chromeOpacity,
                    child: BookSeriesBadge(
                      seriesIndex: details.book.seriesIndex!,
                      compact: compact,
                    ),
                  ),
                ),
              if (isSelectionMode)
                Positioned(
                  top: badgeInset,
                  right: badgeInset,
                  child: _SelectionOrderBadge(
                    order: selectionOrder,
                    compact: compact,
                  ),
                ),
              if (progress > 0)
                Positioned(
                  left: 1,
                  right: 1,
                  bottom: 1,
                  child: Opacity(
                    opacity: chromeOpacity,
                    child: BookCoverProgressBar(
                      progress: progress,
                      borderRadius: radius - 1,
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: compact ? 6 : 8),
          Flexible(
            fit: FlexFit.loose,
            child: Opacity(
              opacity: chromeOpacity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    fit: FlexFit.loose,
                    child: Text(
                      details.book.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: vellumSerifStyle.copyWith(
                        fontSize: compact ? 12.5 : 14.5,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 2 : 3),
                  Text(
                    details.book.creditLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: VellumPalette.textSecondary,
                      fontSize: compact ? 10.5 : 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BookListTile extends StatelessWidget {
  const BookListTile({
    super.key,
    required this.details,
    required this.onTap,
    this.onLongPress,
    this.selectionOrder,
    this.isSelectionMode = false,
    this.coverKey,
    this.hideCover = false,
    this.fadeCoverWithChrome = false,
    this.chromeOpacity = 1.0,
    this.showSeriesBadge = false,
  });

  final BookWithDetails details;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final int? selectionOrder;
  final bool isSelectionMode;
  final Key? coverKey;
  final bool hideCover;
  final bool fadeCoverWithChrome;
  final double chromeOpacity;
  final bool showSeriesBadge;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final progress = details.progressFraction;
    final isSelected = selectionOrder != null;

    return Container(
      decoration: BoxDecoration(
        color: (isSelected ? accent : VellumPalette.surface).withValues(
          alpha: (isSelected ? 0.10 : 1.0) * chromeOpacity,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (isSelected ? accent : VellumPalette.hairline)
              .withValues(alpha: chromeOpacity),
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Row(
            children: [
              SizedBox(
                key: coverKey,
                width: 58,
                height: 58,
                child: Opacity(
                  opacity: hideCover
                      ? 0.0
                      : (fadeCoverWithChrome ? chromeOpacity : 1.0),
                  child: BookCover(book: details.book, borderRadius: 9),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Opacity(
                  opacity: chromeOpacity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (showSeriesBadge &&
                              details.book.seriesIndex != null) ...[
                            BookSeriesBadge(
                              seriesIndex: details.book.seriesIndex!,
                              compact: true,
                            ),
                            const SizedBox(width: 7),
                          ],
                          Expanded(
                            child: Text(
                              details.book.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: vellumSerifStyle.copyWith(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        details.book.creditLine,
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
              ),
              const SizedBox(width: 8),
              if (isSelectionMode)
                _SelectionOrderBadge(order: selectionOrder)
              else
                Opacity(
                  opacity: chromeOpacity,
                  child: Text(
                    details.effectiveTotalDurationMs > 0
                        ? formatHumanRemaining(details.remainingMs)
                        : '',
                    style: vellumTabularStyle.copyWith(
                      color: VellumPalette.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Circular/pill series number badge displayed in the top-left corner of
/// [BookGridCard] in Series view.
class BookSeriesBadge extends StatelessWidget {
  const BookSeriesBadge({
    super.key,
    required this.seriesIndex,
    this.compact = false,
  });

  final String seriesIndex;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = compact ? 20.0 : 24.0;
    return Container(
      height: size,
      constraints: BoxConstraints(minWidth: size),
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: VellumPalette.bg.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(size / 2),
        border: Border.all(color: VellumPalette.hairline),
      ),
      child: Text(
        seriesIndex,
        style: vellumDisplayTabularStyle.copyWith(
          color: VellumPalette.textPrimary,
          fontSize: compact ? 10.5 : 12,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}

/// Bottom edge progress indicator shared by [BookGridCard] and flying covers.
class BookCoverProgressBar extends StatelessWidget {
  const BookCoverProgressBar({
    super.key,
    required this.progress,
    this.borderRadius = 11.0,
  });

  final double progress;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        bottom: Radius.circular(borderRadius),
      ),
      child: LinearProgressIndicator(
        value: progress,
        minHeight: 3.5,
        backgroundColor: Colors.black54,
        valueColor: AlwaysStoppedAnimation<Color>(accent),
      ),
    );
  }
}

class _SelectionOrderBadge extends StatelessWidget {
  const _SelectionOrderBadge({this.order, this.compact = false});

  final int? order;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = order != null;
    final size = compact ? 20.0 : 24.0;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? colorScheme.primary
            : VellumPalette.bg.withValues(alpha: 0.72),
        border: Border.all(
          color: selected ? colorScheme.primary : Colors.white70,
          width: 1.5,
        ),
      ),
      child: selected
          ? Text(
              '$order',
              style: vellumDisplayTabularStyle.copyWith(
                color: colorScheme.onPrimary,
                fontSize: compact ? 10.5 : 12,
                fontWeight: FontWeight.w700,
                height: 1.0,
              ),
            )
          : null,
    );
  }
}

double bookCoverRadiusForViewMode(String viewMode) => switch (viewMode) {
      'list' => 9.0,
      'grid3' => 10.0,
      _ => 12.0,
    };

/// Returns the next view mode in the cycle: `grid` (2x) -> `grid3` (3x) -> `list`.
String nextLibraryViewMode(String viewMode) => switch (viewMode) {
      'grid' => 'grid3',
      'grid3' => 'list',
      _ => 'grid',
    };

/// Shared grid/list sliver for displaying audiobooks.
Widget buildBookCollectionSliver({
  required List<BookWithDetails> books,
  required String viewMode,
  required EdgeInsetsGeometry padding,
  required ValueChanged<BookWithDetails> onTapBook,
  required ValueChanged<BookWithDetails> onLongPressBook,
  int? Function(String bookId)? selectionOrderFor,
  bool isSelectionMode = false,
  Key? Function(String bookId)? coverKeyFor,
  Set<String> hiddenCoverBookIds = const {},
  Set<String> fadeCoverBookIds = const {},
  double chromeOpacity = 1.0,
  bool showSeriesBadge = false,
}) {
  if (viewMode == 'grid' || viewMode == 'grid3') {
    final compact = viewMode == 'grid3';
    return SliverPadding(
      padding: padding,
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: compact ? 148 : 200,
          mainAxisSpacing: compact ? 14 : 18,
          crossAxisSpacing: compact ? 12 : 16,
          childAspectRatio: compact ? 0.62 : 0.68,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final item = books[index];
            return BookGridCard(
              details: item,
              compact: compact,
              isSelectionMode: isSelectionMode,
              selectionOrder: selectionOrderFor?.call(item.book.id),
              coverKey: coverKeyFor?.call(item.book.id),
              hideCover: hiddenCoverBookIds.contains(item.book.id),
              fadeCoverWithChrome: fadeCoverBookIds.contains(item.book.id),
              chromeOpacity: chromeOpacity,
              showSeriesBadge: showSeriesBadge,
              onTap: () => onTapBook(item),
              onLongPress: () => onLongPressBook(item),
            );
          },
          childCount: books.length,
        ),
      ),
    );
  }

  return SliverPadding(
    padding: padding,
    sliver: SliverList.separated(
      itemCount: books.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final item = books[index];
        return BookListTile(
          details: item,
          isSelectionMode: isSelectionMode,
          selectionOrder: selectionOrderFor?.call(item.book.id),
          coverKey: coverKeyFor?.call(item.book.id),
          hideCover: hiddenCoverBookIds.contains(item.book.id),
          fadeCoverWithChrome: fadeCoverBookIds.contains(item.book.id),
          chromeOpacity: chromeOpacity,
          showSeriesBadge: showSeriesBadge,
          onTap: () => onTapBook(item),
          onLongPress: () => onLongPressBook(item),
        );
      },
    ),
  );
}

/// Shared view-mode toggle icon button displaying the active layout.
Widget buildViewModeToggleButton({
  required String viewMode,
  required VoidCallback onToggle,
}) {
  final (tooltip, icon) = switch (viewMode) {
    'grid3' => ('3-column grid view', Icons.apps_rounded),
    'list' => ('List view', Icons.view_agenda_rounded),
    _ => ('Grid view', Icons.grid_view_rounded),
  };
  return IconButton(
    tooltip: tooltip,
    onPressed: onToggle,
    icon: Icon(icon),
  );
}

/// Shared contextual app bar shown while selecting multiple books.
AppBar buildSelectionAppBar({
  required int selectedCount,
  required bool allSelected,
  required VoidCallback onClearSelection,
  required VoidCallback onToggleSelectAll,
  required VoidCallback onEditSelected,
}) {
  return AppBar(
    leading: IconButton(
      tooltip: 'Cancel selection',
      onPressed: onClearSelection,
      icon: const Icon(Icons.close_rounded),
    ),
    title: Text(
      '$selectedCount selected',
      style: vellumDisplayStyle.copyWith(
        fontSize: 22,
        fontWeight: FontWeight.w700,
      ),
    ),
    actions: [
      IconButton(
        tooltip: allSelected ? 'Deselect all' : 'Select all',
        onPressed: onToggleSelectAll,
        icon: Icon(
          allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
        ),
      ),
      IconButton(
        tooltip: 'Edit selected',
        onPressed: selectedCount > 0 ? onEditSelected : null,
        icon: const Icon(Icons.edit_outlined),
      ),
      const SizedBox(width: 4),
    ],
  );
}
