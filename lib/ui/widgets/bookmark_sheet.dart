import 'package:material_ui/material_ui.dart';

import '../../core/utils/time_format.dart';
import '../theme/vellum_theme.dart';

Future<String?> showBookmarkNoteDialog(
  BuildContext context, {
  required String chapterTitle,
  required int positionInChapterMs,
  String initialNote = '',
  bool isEditing = false,
}) {
  final controller = TextEditingController(text: initialNote);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        isEditing ? 'Edit Bookmark' : 'Add Bookmark',
        style: vellumDisplayStyle.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: VellumPalette.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: VellumPalette.hairline),
            ),
            child: Text(
              '$chapterTitle  •  ${formatDuration(positionInChapterMs)}',
              style: vellumTabularStyle.copyWith(
                color: VellumPalette.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            minLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Optional note',
              hintStyle: const TextStyle(color: VellumPalette.textMuted),
              filled: true,
              fillColor: VellumPalette.bg,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: VellumPalette.hairline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: VellumPalette.hairline),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text),
          child: Text(isEditing ? 'Save' : 'Bookmark'),
        ),
      ],
    ),
  );
}
