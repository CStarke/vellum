import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';

/// Returns the uppercase first Unicode character of [book.displayTitle],
/// falling back to `'V'` when empty.
String bookInitialLetter(Book book) {
  final trimmed = book.displayTitle.trim();
  return trimmed.isNotEmpty
      ? String.fromCharCode(trimmed.runes.first).toUpperCase()
      : 'V';
}

/// A book's front cover, with a spine crease and gently worn edges over its
/// artwork. Books without artwork get a stamped leather binding.
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    this.borderRadius = vellumCornerRadius,
    this.showShadow = false,
  });

  final Book book;
  final double borderRadius;

  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final rawPath = book.coverPath?.trim();
    final coverFile = (rawPath != null && rawPath.isNotEmpty)
        ? File(rawPath)
        : null;
    final radius = BorderRadius.circular(borderRadius);

    final front = ClipRRect(
      borderRadius: radius,
      child: CustomPaint(
        foregroundPainter: _WornCoverPainter(radius: borderRadius),
        // Plain binding shows while the artwork loads.
        child: Container(
          constraints: const BoxConstraints.expand(),
          color: Color.lerp(leatherFor(book.id), Colors.black, 0.4),
          child: coverFile != null
              ? Image.file(
                  coverFile,
                  fit: BoxFit.cover,
                  cacheWidth: showShadow ? 800 : 512,
                  errorBuilder: (_, _, _) => _LeatherCover(book: book),
                )
              : _LeatherCover(book: book),
        ),
      ),
    );
    return AspectRatio(
      aspectRatio: 1,
      child: showShadow
          ? DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x73000000),
                    blurRadius: 24,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              child: front,
            )
          : front,
    );
  }
}

class _WornCoverPainter extends CustomPainter {
  const _WornCoverPainter({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    // Rounded spine edge, then the crease where the cover folds open.
    final crease = (size.width * 0.085).clamp(4.0, 26.0);
    final hinge = Rect.fromLTWH(0, 0, crease, size.height);
    canvas.drawRect(
      hinge,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0x73000000),
            Color(0x24FFE9C8),
            Color(0x0D000000),
            Color(0x66000000),
            Color(0x1AFFE9C8),
            Color(0x00000000),
          ],
          stops: [0, 0.22, 0.5, 0.68, 0.82, 1],
        ).createShader(hinge),
    );
    // Handled for years: a little darker toward the far corner.
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x0FFFE2B0), Color(0x00000000), Color(0x40140A04)],
          stops: [0, 0.5, 1],
        ).createShader(bounds),
    );
    final edge = RRect.fromRectAndRadius(
      bounds.deflate(0.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      edge,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0x59000000),
    );
    // Rubbed corners, away from the spine.
    final rub = (size.width * 0.035).clamp(1.5, 8.0);
    final worn = Paint()..color = const Color(0x47D8BC90);
    for (final (y, dir) in [(0.0, 1.0), (size.height, -1.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(size.width, y)
          ..lineTo(size.width - rub * 1.5, y)
          ..quadraticBezierTo(
            size.width - rub * 0.4,
            y + dir * rub * 0.5,
            size.width,
            y + dir * rub * 1.3,
          )
          ..close(),
        worn,
      );
    }
  }

  @override
  bool shouldRepaint(_WornCoverPainter oldDelegate) =>
      oldDelegate.radius != radius;
}

/// A leather binding with the title stamped in gilt.
class _LeatherCover extends StatelessWidget {
  const _LeatherCover({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final gilt = giltFor(Theme.of(context).colorScheme.primary);
    final leather = leatherFor(book.id);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        final isCompact = side < 120;
        const pressed = [
          Shadow(color: Color(0xB3000000), offset: Offset(0, 1)),
        ];
        return DecoratedBox(
          decoration: BoxDecoration(
            color: leather,
            image: DecorationImage(
              image: const AssetImage('assets/textures/leather.webp'),
              repeat: ImageRepeat.repeat,
              scale: 2,
              colorFilter: ColorFilter.mode(leather, BlendMode.modulate),
            ),
          ),
          child: CustomPaint(
            painter: _GiltFramePainter(gilt: gilt, ornate: !isCompact),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                side * (isCompact ? 0.14 : 0.2),
                side * 0.11,
                side * (isCompact ? 0.08 : 0.17),
                side * 0.11,
              ),
              child: Center(
                child: isCompact
                    ? FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          bookInitialLetter(book),
                          style: vellumSerifStyle.copyWith(
                            fontSize: (side * 0.4).clamp(10.0, 48.0),
                            fontWeight: FontWeight.w600,
                            height: 1.1,
                            color: gilt,
                            shadows: pressed,
                          ),
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              book.displayTitle,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: vellumSerifStyle.copyWith(
                                fontSize: (side * 0.092).clamp(12.5, 27.0),
                                fontWeight: FontWeight.w600,
                                height: 1.15,
                                color: gilt,
                                shadows: pressed,
                              ),
                            ),
                          ),
                          Container(
                            width: side * 0.14,
                            height: 1,
                            margin: EdgeInsets.symmetric(
                              vertical: side * 0.035,
                            ),
                            color: gilt.withValues(alpha: 0.6),
                          ),
                          Text(
                            book.creditLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: gilt.withValues(alpha: 0.85),
                              fontSize: (side * 0.06).clamp(9.5, 15.0),
                              shadows: pressed,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GiltFramePainter extends CustomPainter {
  const _GiltFramePainter({required this.gilt, required this.ornate});

  final Color gilt;
  final bool ornate;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, side * 0.006)
      ..color = gilt.withValues(alpha: 0.7);
    // The frame starts past the crease at the spine.
    final frame = Rect.fromLTRB(
      size.width * 0.12,
      side * 0.055,
      size.width - side * 0.055,
      size.height - side * 0.055,
    );
    canvas.drawRect(frame, line);
    if (!ornate) return;
    final inner = frame.deflate(side * 0.022);
    canvas.drawRect(
      inner,
      line
        ..strokeWidth = 0.7
        ..color = gilt.withValues(alpha: 0.4),
    );
    // A small fan pressed into each corner.
    line
      ..strokeWidth = 0.9
      ..color = gilt.withValues(alpha: 0.6);
    for (final (corner, start) in [
      (inner.topLeft, 0.0),
      (inner.topRight, math.pi / 2),
      (inner.bottomRight, math.pi),
      (inner.bottomLeft, math.pi * 1.5),
    ]) {
      for (final r in [0.035, 0.06]) {
        canvas.drawArc(
          Rect.fromCircle(center: corner, radius: side * r),
          start,
          math.pi / 2,
          false,
          line,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_GiltFramePainter oldDelegate) =>
      oldDelegate.gilt != gilt || oldDelegate.ornate != ornate;
}
