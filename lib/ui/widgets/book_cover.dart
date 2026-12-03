import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../theme/vellum_theme.dart';

class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    this.borderRadius = 12,
    this.showShadow = false,
  });

  final Book book;
  final double borderRadius;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final coverFile =
        book.coverPath != null ? File(book.coverPath!) : null;
    final hasFile = coverFile != null && coverFile.existsSync();

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: VellumPalette.hairline, width: 1),
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 28,
                  offset: const Offset(0, 14),
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: 1,
        child: hasFile
            ? Image.file(
                coverFile,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _TypographicCover(book: book),
              )
            : _TypographicCover(book: book),
      ),
    );
  }
}

class _TypographicCover extends StatelessWidget {
  const _TypographicCover({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 72;
        final initial = book.displayTitle.trim().isNotEmpty
            ? book.displayTitle.trim()[0].toUpperCase()
            : 'V';
        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF2A221C),
                Color(0xFF191411),
              ],
            ),
          ),
          padding: EdgeInsets.all(isCompact ? 6 : 14),
          child: isCompact
              ? Center(
                  child: Text(
                    initial,
                    style: vellumSerifStyle.copyWith(
                      fontSize: constraints.maxWidth * 0.42,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 24,
                      height: 2.5,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      book.displayTitle,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: vellumSerifStyle.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      book.creditLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VellumPalette.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
