import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import 'book_cover.dart';
import 'collection_folders.dart';
import 'library_book_tiles.dart';

/// Shared opacity curve for destination grid/list chrome (series badges,
/// titles, progress bars) during expand and collapse flights.
double folderExpandedChromeOpacity(double t, {required bool reverse}) => reverse
    ? (1.0 - t / 0.24).clamp(0.0, 1.0)
    : ((t - 0.55) / 0.45).clamp(0.0, 1.0);

/// Describes a single book cover/spine animating between a folder (shelf or
/// stack) and its expanded Grid/List destination.
class FolderFlightItem {
  const FolderFlightItem({
    required this.details,
    required this.folderRect,
    required this.expandedRect,
    required this.folderAngle,
    required this.folderOpacity,
    required this.spawnedFromAnchor,
    required this.index,
    required this.totalCount,
    this.expandedIntermediateRect,
  });

  final BookWithDetails details;
  final Rect folderRect;
  final Rect expandedRect;
  final Rect? expandedIntermediateRect;
  final double folderAngle;
  final double folderOpacity;
  final bool spawnedFromAnchor;
  final int index;
  final int totalCount;
}

/// Helper for computing the intermediate unfurled cover rectangle for a
/// shelf spine before it flies into [expandedRect].
Rect computeShelfIntermediateRect({
  required Rect spineRect,
  required Rect expandedRect,
  required int index,
  required int visibleSpineCount,
}) {
  final side = math.min(
    math.max(expandedRect.width, 64.0),
    math.max(spineRect.height, 92.0),
  );
  final mid = (visibleSpineCount - 1) / 2.0;
  final fanOffset = (index - mid) * 14.0;
  final centerX = spineRect.center.dx + fanOffset;
  final bottom = spineRect.bottom - 12.0;
  return Rect.fromCenter(
    center: Offset(centerX, bottom - side / 2),
    width: side,
    height: side,
  );
}

/// Overlay layer rendering all flying book covers/spines during an in-place
/// shelf or stack expand/collapse animation.
class FolderFlightOverlay extends StatelessWidget {
  const FolderFlightOverlay({
    super.key,
    required this.progress,
    required this.reverse,
    required this.isShelfMode,
    required this.items,
    required this.endCornerRadius,
    this.isGridMode = true,
    this.compactGrid = false,
    this.showSeriesBadge = false,
  });

  final Animation<double> progress;
  final bool reverse;
  final bool isShelfMode;
  final List<FolderFlightItem> items;
  final double endCornerRadius;
  final bool isGridMode;
  final bool compactGrid;
  final bool showSeriesBadge;

  @override
  Widget build(BuildContext context) {
    // Draw back-to-front so front stack cover (#0) stays on top when converging.
    final ordered = [...items]..sort((a, b) => b.index.compareTo(a.index));
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          // Reverse mirrors the exact forward geometry timeline cleanly.
          final p = reverse ? (1.0 - progress.value) : progress.value;
          final chromeOpacity =
              folderExpandedChromeOpacity(progress.value, reverse: reverse);
          final stackBadgeOpacity = reverse
              ? ((progress.value - 0.58) / 0.36).clamp(0.0, 1.0)
              : (1.0 - progress.value / 0.24).clamp(0.0, 1.0);

          return Stack(
            children: [
              for (final item in ordered)
                isShelfMode
                    ? _buildShelfBook(item, p, chromeOpacity)
                    : _buildStackBook(item, p, chromeOpacity, stackBadgeOpacity),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _gridChromeOverlays(
    FolderFlightItem item,
    double chromeOpacity,
  ) {
    if (!isGridMode || chromeOpacity <= 0.001) return const [];
    final progressValue = item.details.progressFraction;
    final seriesIndex = item.details.book.seriesIndex;
    final badgeInset = compactGrid ? 6.0 : 8.0;
    return [
      if (showSeriesBadge && seriesIndex != null)
        Positioned(
          top: badgeInset,
          left: badgeInset,
          child: Opacity(
            opacity: chromeOpacity,
            child: BookSeriesBadge(
              seriesIndex: seriesIndex,
              compact: compactGrid,
            ),
          ),
        ),
      if (progressValue > 0)
        Positioned(
          left: 1,
          right: 1,
          bottom: 1,
          child: Opacity(
            opacity: chromeOpacity,
            child: BookCoverProgressBar(
              progress: progressValue,
              borderRadius: endCornerRadius - 1,
            ),
          ),
        ),
    ];
  }

  Widget _buildFlyingCard({
    required FolderFlightItem item,
    required Rect rect,
    required double radius,
    required double opacity,
    required double shadowAlpha,
    required double flyT,
    double angle = 0.0,
    List<Widget> extraLayers = const [],
  }) {
    Widget card = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: shadowAlpha * math.sin(flyT * math.pi),
            ),
            blurRadius: lerpDouble(0, 16, math.sin(flyT * math.pi))!,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            BookCover(book: item.details.book, borderRadius: radius),
            ...extraLayers,
          ],
        ),
      ),
    );
    if (angle != 0.0) {
      card = Transform.rotate(angle: angle, child: card);
    }
    return Positioned(
      left: rect.left,
      top: rect.top,
      width: math.max(rect.width, 1.0),
      height: math.max(rect.height, 1.0),
      child: Opacity(opacity: opacity, child: card),
    );
  }

  Widget _buildShelfBook(
    FolderFlightItem item,
    double p,
    double chromeOpacity,
  ) {
    final intermediate = item.expandedIntermediateRect ?? item.folderRect;

    // Beat 1 (0.00 -> 0.36): spines unfurl/widen to full cover proportion.
    const beat1End = 0.36;
    final beat1Raw = (p / beat1End).clamp(0.0, 1.0);
    final beat1T = Curves.easeOutCubic.transform(beat1Raw);

    // Beat 2 (0.30 -> 0.94, lightly staggered): expanded covers fly into slots.
    final stagger = math.min(item.index * 0.024, 0.14);
    final flyStart = 0.30 + stagger;
    final flyEnd = math.min(0.92 + stagger * 0.35, 0.99);
    final flyRaw = ((p - flyStart) / (flyEnd - flyStart)).clamp(0.0, 1.0);
    final flyT = Curves.easeInOutCubic.transform(flyRaw);

    late final Rect rect;
    if (p <= beat1End) {
      final widenedRect = Rect.lerp(item.folderRect, intermediate, beat1T)!;
      rect = flyT > 0
          ? Rect.lerp(widenedRect, item.expandedRect, flyT)!
          : widenedRect;
    } else {
      rect = Rect.lerp(intermediate, item.expandedRect, flyT)!;
    }

    final radius = lerpDouble(
      lerpDouble(3.5, 11.0, beat1T)!,
      endCornerRadius,
      flyT,
    )!;
    final spineOverlayOpacity = 1.0 - (beat1Raw * 1.15).clamp(0.0, 1.0);

    return _buildFlyingCard(
      item: item,
      rect: rect,
      radius: radius,
      opacity: 1.0,
      shadowAlpha: 0.45,
      flyT: flyT,
      extraLayers: [
        if (spineOverlayOpacity > 0.01)
          BookSpineGraphic(
            details: item.details,
            overrideWidth: rect.width,
            overrideHeight: rect.height,
            overlayOpacity: spineOverlayOpacity,
          ),
        ..._gridChromeOverlays(item, chromeOpacity),
      ],
    );
  }

  Widget _buildStackBook(
    FolderFlightItem item,
    double p,
    double chromeOpacity,
    double stackBadgeOpacity,
  ) {
    final stagger = math.min(item.index * 0.032, 0.18);
    final flyStart = stagger * 0.7;
    final flyEnd = math.min(0.84 + stagger * 0.8, 0.99);
    final raw = ((p - flyStart) / (flyEnd - flyStart)).clamp(0.0, 1.0);
    final flyT = Curves.easeInOutCubic.transform(raw);

    final rect = item.spawnedFromAnchor
        ? Rect.lerp(
            Rect.fromCenter(
              center: item.folderRect.center,
              width: item.folderRect.width * 0.55,
              height: item.folderRect.height * 0.55,
            ),
            item.expandedRect,
            flyT,
          )!
        : Rect.lerp(item.folderRect, item.expandedRect, flyT)!;

    final angle = lerpDouble(
      item.folderAngle,
      0.0,
      Curves.easeOutCubic.transform((raw * 1.3).clamp(0.0, 1.0)),
    )!;

    final opacity = item.spawnedFromAnchor
        ? Curves.easeOut.transform((raw * 2.4).clamp(0.0, 1.0))
        : lerpDouble(
            item.folderOpacity,
            1.0,
            (raw * 1.8).clamp(0.0, 1.0),
          )!;

    final radius = lerpDouble(
      item.index == 0 ? 12.0 : 11.0,
      endCornerRadius,
      flyT,
    )!;

    return _buildFlyingCard(
      item: item,
      rect: rect,
      radius: radius,
      opacity: opacity,
      shadowAlpha: 0.48,
      flyT: flyT,
      angle: angle,
      extraLayers: [
        ..._gridChromeOverlays(item, chromeOpacity),
        if (item.index == 0 && stackBadgeOpacity > 0.001)
          Positioned(
            top: item.totalCount > 1
                ? (compactGrid ? 3 : 6)
                : (compactGrid ? 6 : 8),
            right: item.totalCount > 1
                ? (compactGrid ? 3 : 6)
                : (compactGrid ? 6 : 8),
            child: Opacity(
              opacity: stackBadgeOpacity,
              child: StackCountBadge(count: item.totalCount),
            ),
          ),
      ],
    );
  }
}
