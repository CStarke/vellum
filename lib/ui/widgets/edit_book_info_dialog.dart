import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import 'metadata_edit_widgets.dart';

/// Opens the editor for one [book] and saves or resets its metadata.
///
/// Returns `true` if changes were saved or reset, `false` if canceled.
Future<bool> runEditBookInfoFlow(
  BuildContext context,
  WidgetRef ref,
  Book book,
) async {
  final controller = ref.read(libraryControllerProvider);
  final result = await showDialog<BookInfoEditResult>(
    context: context,
    builder: (_) => EditBookInfoDialog(
      book: book,
      onPickCover: controller.pickCoverImage,
    ),
  );
  if (result == null) return false;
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
  return true;
}

class BookInfoEditResult {
  const BookInfoEditResult({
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

class EditBookInfoDialog extends StatefulWidget {
  const EditBookInfoDialog({
    super.key,
    required this.book,
    required this.onPickCover,
  });

  final Book book;
  final Future<String?> Function() onPickCover;

  @override
  State<EditBookInfoDialog> createState() =>
      _EditBookInfoDialogState();
}

class _EditBookInfoDialogState extends State<EditBookInfoDialog> {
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
      insetPadding: vellumEditDialogInset,
      contentPadding: vellumEditDialogPadding,
      title: Text(
        'Edit Book Info',
        style: vellumDisplayStyle.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          // Room for the first floating labels.
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  VellumCoverTile(
                    coverPath: _coverPath,
                    changed: _coverPath != widget.book.coverPath,
                    onPick: () async {
                      final picked = await widget.onPickCover();
                      if (picked != null && mounted) {
                        setState(() => _coverPath = picked);
                      }
                    },
                    onClear: () => setState(() => _coverPath = null),
                    onUndo: () =>
                        setState(() => _coverPath = widget.book.coverPath),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        TextField(
                          controller: _authorController,
                          decoration: const InputDecoration(labelText: 'Author'),
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: vellumEditFieldGap),
                        TextField(
                          controller: _narratorController,
                          decoration: const InputDecoration(labelText: 'Narrator'),
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: vellumEditFieldGap),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(labelText: 'Title'),
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: vellumEditFieldGap),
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
            ],
          ),
        ),
      ),
      actions: [
        VellumEditDialogActions(
          onReset: () => Navigator.of(context).pop(
            const BookInfoEditResult(resetToTags: true),
          ),
          onCancel: () => Navigator.of(context).pop(),
          onSave: () => Navigator.of(context).pop(
            BookInfoEditResult(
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
