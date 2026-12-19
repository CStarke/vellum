import 'package:material_ui/material_ui.dart';

import '../../core/utils/time_format.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';

Future<String?> showBookmarkNoteDialog(
  BuildContext context, {
  required String chapterTitle,
  required int positionInChapterMs,
  String initialNote = '',
  bool isEditing = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _BookmarkNoteDialog(
      chapterTitle: chapterTitle,
      positionInChapterMs: positionInChapterMs,
      initialNote: initialNote,
      isEditing: isEditing,
    ),
  );
}

class _BookmarkNoteDialog extends StatefulWidget {
  const _BookmarkNoteDialog({
    required this.chapterTitle,
    required this.positionInChapterMs,
    required this.initialNote,
    required this.isEditing,
  });

  final String chapterTitle;
  final int positionInChapterMs;
  final String initialNote;
  final bool isEditing;

  @override
  State<_BookmarkNoteDialog> createState() => _BookmarkNoteDialogState();
}

class _BookmarkNoteDialogState extends State<_BookmarkNoteDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.isEditing ? 'Edit Bookmark' : 'Add Bookmark',
        style: vellumDisplayStyle.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: VellumPalette.surface,
                borderRadius: BorderRadius.circular(vellumCornerRadius),
                border: Border.all(color: VellumPalette.hairline),
              ),
              child: Text(
                '${widget.chapterTitle}  •  ${formatDuration(widget.positionInChapterMs)}',
                style: vellumTabularStyle.copyWith(
                  color: VellumPalette.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 3,
              minLines: 2,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (text) => Navigator.of(context).pop(text),
              decoration: const InputDecoration(
                hintText: 'Optional note',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(widget.isEditing ? 'Save' : 'Bookmark'),
        ),
      ],
    );
  }
}
