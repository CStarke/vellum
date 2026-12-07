import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/library_grouping.dart';
import '../theme/vellum_theme.dart';
import 'book_cover.dart';

int _stableSeed(String value) {
  var hash = 0x811c9dc5;
  for (var i = 0; i < value.length; i++) {
    hash ^= value.codeUnitAt(i);
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

/// Deterministic spine width (28–33dp) matching [BookSpineGraphic].
double bookSpineWidthFor(Book book) => 28.0 + (_stableSeed(book.id) % 6);

/// Folder-style bookshelf tile showing centered, upright book spines resting on
/// a thick procedural wood-grain shelf plank with a centered collection title.
class ShelfFolderTile extends StatelessWidget {
  const ShelfFolderTile({
    super.key,
    required this.section,
    required this.onTap,
    this.itemKeyFor,
    this.overflowKey,
    this.hideSpines = false,
  });

  final LibrarySection section;
  final VoidCallback onTap;
  final Key? Function(String bookId)? itemKeyFor;
  final Key? overflowKey;
  final bool hideSpines;

  @override
  Widget build(BuildContext context) {
    final title = section.title ?? 'Library';

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: VellumNoSplashInkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            const horizontalInset = 12.0;
            const spineGap = 3.5;
            const overflowBadgeWidth = 28.0;
            final usableWidth =
                (constraints.maxWidth - horizontalInset * 2).clamp(
              80.0,
              double.infinity,
            );

            final fitting = _fitBooksOnShelf(
              books: section.books,
              usableWidth: usableWidth,
              spineGap: spineGap,
              overflowBadgeWidth: overflowBadgeWidth,
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 124,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: horizontalInset,
                    ),
                    child: Opacity(
                      opacity: hideSpines ? 0.0 : 1.0,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < fitting.visibleBooks.length; i++) ...[
                            if (i > 0) const SizedBox(width: spineGap),
                            BookSpineGraphic(
                              key: itemKeyFor?.call(
                                fitting.visibleBooks[i].book.id,
                              ),
                              details: fitting.visibleBooks[i],
                            ),
                          ],
                          if (fitting.hiddenCount > 0) ...[
                            if (fitting.visibleBooks.isNotEmpty)
                              const SizedBox(width: spineGap),
                            _OverflowSpineBadge(
                              key: overflowKey,
                              count: fitting.hiddenCount,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                _WoodGrainShelfPlank(
                  seed: _stableSeed(title),
                  title: title,
                  bookCount: section.books.length,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  ({List<BookWithDetails> visibleBooks, int hiddenCount}) _fitBooksOnShelf({
    required List<BookWithDetails> books,
    required double usableWidth,
    required double spineGap,
    required double overflowBadgeWidth,
  }) {
    if (books.isEmpty) {
      return (visibleBooks: const [], hiddenCount: 0);
    }

    // Greedily fit books, backing off if needed to reserve room for +N badge.
    var count = 0;
    var usedWidth = 0.0;
    for (final item in books) {
      final w = bookSpineWidthFor(item.book);
      final needed = count == 0 ? w : spineGap + w;
      if (usedWidth + needed <= usableWidth) {
        usedWidth += needed;
        count++;
      } else {
        break;
      }
    }

    if (count == books.length) {
      return (visibleBooks: books, hiddenCount: 0);
    }

    while (count > 1) {
      final badgeNeeded = spineGap + overflowBadgeWidth;
      if (usedWidth + badgeNeeded <= usableWidth) {
        break;
      }
      final removedWidth = bookSpineWidthFor(books[count - 1].book);
      usedWidth -= spineGap + removedWidth;
      count--;
    }

    count = count.clamp(1, books.length);
    return (
      visibleBooks: books.take(count).toList(),
      hiddenCount: books.length - count,
    );
  }
}

/// Upright 3D-shaded spine representation for a shelf book. Also reused during
/// shelf expand/collapse flight animations.
class BookSpineGraphic extends StatelessWidget {
  const BookSpineGraphic({
    super.key,
    required this.details,
    this.overrideWidth,
    this.overrideHeight,
    this.overlayOpacity = 1.0,
  });

  final BookWithDetails details;
  final double? overrideWidth;
  final double? overrideHeight;
  final double overlayOpacity;

  @override
  Widget build(BuildContext context) {
    final seed = _stableSeed(details.book.id);
    final width = overrideWidth ?? bookSpineWidthFor(details.book);
    final height = overrideHeight ?? (104.0 + ((seed >> 4) % 21)); // 104..124dp
    final rawPath = details.book.coverPath?.trim();
    final coverFile =
        (rawPath != null && rawPath.isNotEmpty) ? File(rawPath) : null;

    return Container(
      width: width,
      height: height,
      decoration: _spineShellDecoration(shadowAlpha: 0.48 * overlayOpacity),
      clipBehavior: Clip.antiAlias,
      child: Opacity(
        opacity: overlayOpacity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (coverFile != null)
              Image.file(
                coverFile,
                fit: BoxFit.cover,
                alignment: Alignment.center,
                cacheHeight: 384,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) =>
                    _ClothSpineFallback(book: details.book, seed: seed),
              )
            else
              _ClothSpineFallback(book: details.book, seed: seed),
            const _SpineCylinderOverlay(highlightAlpha: 0.16, edgeShadowAlpha: 0.32),
            const _SpineBottomShadow(),
          ],
        ),
      ),
    );
  }
}

BoxDecoration _spineShellDecoration({
  Color? color,
  double shadowAlpha = 0.48,
}) {
  return BoxDecoration(
    color: color,
    borderRadius: const BorderRadius.vertical(
      top: Radius.circular(3.5),
      bottom: Radius.circular(1),
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: shadowAlpha),
        blurRadius: 4,
        offset: const Offset(1, 1),
      ),
    ],
  );
}

class _SpineCylinderOverlay extends StatelessWidget {
  const _SpineCylinderOverlay({
    required this.highlightAlpha,
    required this.edgeShadowAlpha,
  });

  final double highlightAlpha;
  final double edgeShadowAlpha;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Colors.white.withValues(alpha: highlightAlpha),
            Colors.transparent,
            Colors.black.withValues(alpha: edgeShadowAlpha),
          ],
          stops: const [0.0, 0.28, 1.0],
        ),
      ),
    );
  }
}

class _SpineBottomShadow extends StatelessWidget {
  const _SpineBottomShadow();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: 4,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Colors.black.withValues(alpha: 0.38),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClothSpineFallback extends StatelessWidget {
  const _ClothSpineFallback({required this.book, required this.seed});

  final Book book;
  final int seed;

  static const _clothColors = [
    Color(0xFF4B2B23),
    Color(0xFF2B3B3A),
    Color(0xFF333B4C),
    Color(0xFF47372B),
    Color(0xFF462F3F),
    Color(0xFF374330),
  ];

  @override
  Widget build(BuildContext context) {
    final bg = _clothColors[seed % _clothColors.length];
    final initial = bookInitialLetter(book);

    return ColoredBox(
      color: bg,
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            height: 1.5,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: Colors.white.withValues(alpha: 0.22),
          ),
          const SizedBox(height: 6),
          Text(
            initial,
            style: vellumSerifStyle.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: VellumPalette.textPrimary.withValues(alpha: 0.85),
            ),
          ),
          const Spacer(),
          Container(
            height: 1.5,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: Colors.white.withValues(alpha: 0.16),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _OverflowSpineBadge extends StatelessWidget {
  const _OverflowSpineBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final foil = Color.lerp(const Color(0xFFD6B57A), accent, 0.35)!;

    return Container(
      width: 28,
      height: 108,
      decoration: _spineShellDecoration(color: const Color(0xFF2B211C)),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _SpineCylinderOverlay(highlightAlpha: 0.14, edgeShadowAlpha: 0.34),
          const _SpineBottomShadow(),
          // Foil bands + framed upright +N spine plate.
          Column(
            children: [
              const SizedBox(height: 9),
              Container(
                height: 1.5,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: foil.withValues(alpha: 0.62),
              ),
              const SizedBox(height: 3),
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: 5),
                color: foil.withValues(alpha: 0.28),
              ),
              const Spacer(),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                padding: const EdgeInsets.symmetric(
                  horizontal: 2.5,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF191310).withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(
                    color: foil.withValues(alpha: 0.55),
                    width: 0.9,
                  ),
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '+$count',
                    maxLines: 1,
                    style: vellumDisplayTabularStyle.copyWith(
                      color: const Color(0xFFF3E8D8),
                      fontSize: count >= 10 ? 10.0 : 11.0,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: 5),
                color: foil.withValues(alpha: 0.28),
              ),
              const SizedBox(height: 3),
              Container(
                height: 1.5,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: foil.withValues(alpha: 0.62),
              ),
              const SizedBox(height: 9),
            ],
          ),
        ],
      ),
    );
  }
}

class _WoodGrainShelfPlank extends StatelessWidget {
  const _WoodGrainShelfPlank({
    required this.seed,
    required this.title,
    required this.bookCount,
  });

  final int seed;
  final String title;
  final int bookCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.62),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        painter: _WoodGrainPlankPainter(seed: seed),
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 42),
                child: Center(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: vellumSerifStyle.copyWith(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFF3E8D8),
                      shadows: const [
                        Shadow(
                          color: Color(0xCC0D0805),
                          offset: Offset(0, 1),
                          blurRadius: 2.5,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: Text(
                  '$bookCount',
                  style: vellumDisplayTabularStyle.copyWith(
                    color: const Color(0xFFE3D3BE).withValues(alpha: 0.72),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    shadows: const [
                      Shadow(
                        color: Color(0xB30D0805),
                        offset: Offset(0, 1),
                        blurRadius: 2,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WoodGrainPlankPainter extends CustomPainter {
  const _WoodGrainPlankPainter({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final faceRect = Offset.zero & size;

    // Solid walnut wood plank face.
    final facePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF5A4232),
          Color(0xFF3E2C21),
          Color(0xFF2F2017),
          Color(0xFF1E140E),
        ],
        stops: [0.0, 0.16, 0.74, 1.0],
      ).createShader(faceRect);
    canvas.drawRect(faceRect, facePaint);

    // Procedural organic wood-grain fibers & subtle knot across the plank face.
    canvas.save();
    canvas.clipRect(faceRect);

    final rng = math.Random(seed);
    final phase = rng.nextDouble() * math.pi * 2;
    const grainLines = 12;
    final grainStepY = (faceRect.height - 4.0) / grainLines;

    for (var i = 0; i < grainLines; i++) {
      final isLight = i % 3 == 0;
      final baseY = 2.5 + (i * grainStepY);
      final amp = 0.75 + rng.nextDouble() * 1.25;
      final freq = 0.015 + rng.nextDouble() * 0.014;
      final pOffset = phase + i * 0.9;

      final path = Path()..moveTo(0, baseY);
      const step = 18.0;
      for (var x = step; x <= size.width + step; x += step) {
        final y = baseY +
            math.sin(x * freq + pOffset) * amp +
            math.cos(x * freq * 0.45 + pOffset * 1.3) * (amp * 0.45);
        path.lineTo(x, y);
      }

      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7 + (i % 2) * 0.55
          ..color = isLight
              ? const Color(0xFF6B4F3D).withValues(alpha: 0.24)
              : const Color(0xFF19100B).withValues(alpha: 0.36),
      );
    }

    // Subtle wood knot ring.
    final knotX = size.width * (0.16 + rng.nextDouble() * 0.68);
    final knotY = faceRect.height * (0.35 + rng.nextDouble() * 0.32);
    for (var ring = 0; ring < 3; ring++) {
      final rx = 9.0 + ring * 5.5;
      final ry = 2.4 + ring * 1.5;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(knotX, knotY), width: rx * 2, height: ry * 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..color = const Color(0xFF1A110B).withValues(alpha: 0.34 - ring * 0.08),
      );
    }

    canvas.restore();

    // Subtle top edge highlight where spines sit flush.
    canvas.drawLine(
      const Offset(0, 0.5),
      Offset(size.width, 0.5),
      Paint()
        ..color = const Color(0xFF6E5340).withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _WoodGrainPlankPainter oldDelegate) =>
      oldDelegate.seed != seed;
}

/// Compact count badge displayed in the top-right corner of [StackFolderCard].
class StackCountBadge extends StatelessWidget {
  const StackCountBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: VellumPalette.bg.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: VellumPalette.hairline),
      ),
      child: Text(
        '$count',
        style: vellumDisplayTabularStyle.copyWith(
          color: VellumPalette.textPrimary,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}

/// Folder-style layered cover stack card for a grouped collection.
class StackFolderCard extends StatelessWidget {
  const StackFolderCard({
    super.key,
    required this.section,
    required this.onTap,
    this.itemKeyFor,
    this.hideCovers = false,
    this.compact = false,
  });

  /// Rotation angles applied to stacked covers 0 (front), 1, and 2.
  static const List<double> layerAngles = [0.0, -0.055, 0.075];

  /// Initial opacities for stacked covers 0 (front), 1, and 2.
  static const List<double> layerOpacities = [1.0, 0.88, 0.72];

  final LibrarySection section;
  final VoidCallback onTap;
  final Key? Function(String bookId)? itemKeyFor;
  final bool hideCovers;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final title = section.title ?? 'Library';
    final books = section.books;
    final count = books.length;
    if (books.isEmpty) {
      return const SizedBox.shrink();
    }

    return VellumNoSplashInkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (books.length >= 3)
                  _buildBackStackLayer(
                    book: books[2].book,
                    padding: const EdgeInsets.fromLTRB(12, 2, 2, 10),
                    opacity: hideCovers ? 0.0 : layerOpacities[2],
                    angle: layerAngles[2],
                  ),
                if (books.length >= 2)
                  _buildBackStackLayer(
                    book: books[1].book,
                    padding: const EdgeInsets.fromLTRB(2, 5, 10, 5),
                    opacity: hideCovers ? 0.0 : layerOpacities[1],
                    angle: layerAngles[1],
                  ),
                Positioned.fill(
                  child: Padding(
                    padding: books.length > 1
                        ? const EdgeInsets.fromLTRB(6, 8, 6, 2)
                        : EdgeInsets.zero,
                    child: Opacity(
                      opacity: hideCovers ? 0.0 : layerOpacities[0],
                      child: KeyedSubtree(
                        key: itemKeyFor?.call(books.first.book.id),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.52),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: BookCover(
                            book: books.first.book,
                            borderRadius: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: books.length > 1
                      ? (compact ? 11 : 14)
                      : (compact ? 6 : 8),
                  right: books.length > 1
                      ? (compact ? 9 : 12)
                      : (compact ? 6 : 8),
                  child: StackCountBadge(count: count),
                ),
              ],
            ),
          ),
          SizedBox(height: compact ? 6 : 8),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: vellumSerifStyle.copyWith(
              fontSize: compact ? 12.5 : 14.5,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '$count ${count == 1 ? 'book' : 'books'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: VellumPalette.textSecondary,
              fontSize: compact ? 10.5 : 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackStackLayer({
    required Book book,
    required EdgeInsets padding,
    required double opacity,
    required double angle,
  }) {
    return Positioned.fill(
      child: Padding(
        padding: padding,
        child: Opacity(
          opacity: opacity,
          child: KeyedSubtree(
            key: itemKeyFor?.call(book.id),
            child: Transform.rotate(
              angle: angle,
              child: BookCover(book: book, borderRadius: 11),
            ),
          ),
        ),
      ),
    );
  }
}
