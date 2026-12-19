import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';

/// Shared cover picker row with thumbnail preview and clear button for
/// single-book and batch metadata edit dialogs.
class VellumCoverPickerRow extends StatelessWidget {
  const VellumCoverPickerRow({
    super.key,
    required this.coverPath,
    required this.onPick,
    required this.onClear,
    this.isCleared = false,
    this.clearTooltip = 'Clear cover',
    this.leading,
  });

  final String? coverPath;
  final VoidCallback onPick;
  final VoidCallback onClear;
  final bool isCleared;
  final String clearTooltip;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final label = isCleared
        ? 'Cover cleared'
        : (coverPath != null ? 'Change Cover' : 'Choose Cover');
    return Row(
      children: [
        ?leading,
        if (coverPath != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(
              File(coverPath!),
              width: 38,
              height: 38,
              fit: BoxFit.cover,
              cacheWidth: 128,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: OutlinedButton.icon(
            onPressed: onPick,
            icon: const Icon(Icons.image_outlined, size: 17),
            label: Text(label),
          ),
        ),
        if (coverPath != null || isCleared) ...[
          const SizedBox(width: 6),
          IconButton(
            tooltip: clearTooltip,
            onPressed: onClear,
            icon: const Icon(Icons.hide_image_outlined),
          ),
        ],
      ],
    );
  }
}

/// Shared Reset / Cancel / Save action bar for metadata edit dialogs.
class VellumEditDialogActions extends StatelessWidget {
  const VellumEditDialogActions({
    super.key,
    required this.onReset,
    required this.onCancel,
    required this.onSave,
  });

  final VoidCallback onReset;
  final VoidCallback onCancel;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        TextButton.icon(
          onPressed: onReset,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          icon: const Icon(Icons.restore_rounded, size: 17),
          label: const Text('Reset'),
        ),
        const Spacer(),
        TextButton(
          onPressed: onCancel,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 6),
        FilledButton(
          onPressed: onSave,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Result returned from [BatchEditBooksDialog].
class BatchEditDialogResult {
  const BatchEditDialogResult({
    this.updateAuthor = false,
    this.author,
    this.updateNarrator = false,
    this.narrator,
    this.updateSeriesName = false,
    this.seriesName,
    this.updateCover = false,
    this.coverPath,
    this.seriesIndicesByBookId,
    this.resetToTags = false,
  });

  final bool updateAuthor;
  final String? author;
  final bool updateNarrator;
  final String? narrator;
  final bool updateSeriesName;
  final String? seriesName;
  final bool updateCover;
  final String? coverPath;
  final Map<String, String>? seriesIndicesByBookId;
  final bool resetToTags;
}

/// Shared ordered multi-select state and actions for library book screens.
mixin BookMultiSelectMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  final List<String> selectedBookIds = <String>[];

  bool get isSelectionMode => selectedBookIds.isNotEmpty;

  int? selectionOrderFor(String bookId) {
    final idx = selectedBookIds.indexOf(bookId);
    return idx >= 0 ? idx + 1 : null;
  }

  void toggleBookSelection(String bookId) {
    setState(() {
      if (selectedBookIds.contains(bookId)) {
        selectedBookIds.remove(bookId);
      } else {
        selectedBookIds.add(bookId);
      }
    });
  }

  void clearSelection() {
    if (selectedBookIds.isEmpty) return;
    setState(() => selectedBookIds.clear());
  }

  void toggleSelectAllBooks(List<BookWithDetails> visibleBooks) {
    final visibleIds = [for (final item in visibleBooks) item.book.id];
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(selectedBookIds.contains);
    setState(() {
      if (allSelected) {
        selectedBookIds.clear();
      } else {
        for (final id in visibleIds) {
          if (!selectedBookIds.contains(id)) {
            selectedBookIds.add(id);
          }
        }
      }
    });
  }

  List<Book> resolveSelectedBooks(List<BookWithDetails> available) {
    final byId = {for (final item in available) item.book.id: item.book};
    return [
      for (final id in selectedBookIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  Future<void> editSelectedBooks(List<BookWithDetails> available) async {
    final selected = resolveSelectedBooks(available);
    if (selected.isEmpty) return;
    final saved = await runBatchEditFlow(context, ref, selected);
    if (saved && mounted) {
      clearSelection();
    }
  }
}

/// Opens the batch edit dialog for [selectedBooks] and applies any confirmed
/// metadata changes or resets via [LibraryController].
///
/// Returns `true` if changes were saved or reset, `false` if canceled.
Future<bool> runBatchEditFlow(
  BuildContext context,
  WidgetRef ref,
  List<Book> selectedBooks,
) async {
  if (selectedBooks.isEmpty) return false;
  final controller = ref.read(libraryControllerProvider);
  final result = await showDialog<BatchEditDialogResult>(
    context: context,
    builder: (_) => BatchEditBooksDialog(
      books: selectedBooks,
      onPickCover: controller.pickCoverImage,
    ),
  );
  if (result == null) return false;

  if (result.resetToTags) {
    await controller.resetMultipleBooksMetadata(selectedBooks);
  } else {
    await controller.updateMultipleBooksMetadata(
      books: selectedBooks,
      updateAuthor: result.updateAuthor,
      author: result.author,
      updateNarrator: result.updateNarrator,
      narrator: result.narrator,
      updateSeriesName: result.updateSeriesName,
      seriesName: result.seriesName,
      updateCover: result.updateCover,
      coverPath: result.coverPath,
      seriesIndicesByBookId: result.seriesIndicesByBookId,
    );
  }
  return true;
}

class BatchEditBooksDialog extends StatefulWidget {
  const BatchEditBooksDialog({
    super.key,
    required this.books,
    required this.onPickCover,
  });

  final List<Book> books;
  final Future<String?> Function() onPickCover;

  @override
  State<BatchEditBooksDialog> createState() => _BatchEditBooksDialogState();
}

class _BatchEditBooksDialogState extends State<BatchEditBooksDialog> {
  late final TextEditingController _authorController;
  late final TextEditingController _narratorController;
  late final TextEditingController _seriesNameController;
  late final TextEditingController _startIndexController;

  late final bool _mixedAuthor;
  late final bool _mixedNarrator;
  late final bool _mixedSeriesName;

  bool _updateAuthor = false;
  bool _updateNarrator = false;
  bool _updateSeriesName = false;
  bool _updateCover = false;
  String? _coverPath;

  bool _autoNumber = false;
  late List<Book> _orderedBooks;

  @override
  void initState() {
    super.initState();
    _orderedBooks = List<Book>.of(widget.books);

    final sharedAuthor = _sharedValue((b) => b.author);
    final sharedNarrator = _sharedValue((b) => b.narrator);
    final sharedSeries = _sharedValue((b) => b.seriesName);

    _mixedAuthor = sharedAuthor == null && _hasAnyNonEmpty((b) => b.author);
    _mixedNarrator =
        sharedNarrator == null && _hasAnyNonEmpty((b) => b.narrator);
    _mixedSeriesName =
        sharedSeries == null && _hasAnyNonEmpty((b) => b.seriesName);

    _authorController = TextEditingController(text: sharedAuthor ?? '');
    _narratorController = TextEditingController(text: sharedNarrator ?? '');
    _seriesNameController = TextEditingController(text: sharedSeries ?? '');
    _startIndexController = TextEditingController(text: '1');
    _coverPath = _sharedValue((b) => b.coverPath);
  }

  String? _sharedValue(String? Function(Book) pick) {
    if (widget.books.isEmpty) return null;
    final first = pick(widget.books.first)?.trim() ?? '';
    for (final book in widget.books.skip(1)) {
      if ((pick(book)?.trim() ?? '') != first) return null;
    }
    return first.isEmpty ? null : first;
  }

  bool _hasAnyNonEmpty(String? Function(Book) pick) =>
      widget.books.any((b) => (pick(b)?.trim().isNotEmpty ?? false));

  @override
  void dispose() {
    _authorController.dispose();
    _narratorController.dispose();
    _seriesNameController.dispose();
    _startIndexController.dispose();
    super.dispose();
  }

  int get _startNumber {
    final parsed = int.tryParse(_startIndexController.text);
    if (parsed == null || parsed < 1) return 1;
    return parsed;
  }

  bool get _hasAnyUpdate =>
      _updateAuthor ||
      _updateNarrator ||
      _updateSeriesName ||
      _updateCover ||
      _autoNumber;

  void _moveBook(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _orderedBooks.length) return;
    setState(() {
      final item = _orderedBooks.removeAt(index);
      _orderedBooks.insert(target, item);
    });
  }

  Future<void> _confirmReset() async {
    final count = widget.books.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset $count ${count == 1 ? 'book' : 'books'}?'),
        content: const Text(
          'Custom title, author, narrator, series, and cover edits on the selected books will be replaced with tags from your audio files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.of(context).pop(const BatchEditDialogResult(resetToTags: true));
    }
  }

  void _submit() {
    Map<String, String>? indices;
    if (_autoNumber) {
      final start = _startNumber;
      indices = {
        for (var i = 0; i < _orderedBooks.length; i++)
          _orderedBooks[i].id: '${start + i}',
      };
    }

    Navigator.of(context).pop(
      BatchEditDialogResult(
        updateAuthor: _updateAuthor,
        author: _authorController.text,
        updateNarrator: _updateNarrator,
        narrator: _narratorController.text,
        updateSeriesName: _updateSeriesName,
        seriesName: _seriesNameController.text,
        updateCover: _updateCover,
        coverPath: _coverPath,
        seriesIndicesByBookId: indices,
      ),
    );
  }

  InputDecoration _fieldDecoration({
    required String label,
    required bool enabled,
    required bool mixed,
    required String text,
  }) {
    String? hint;
    if (!enabled && mixed) {
      hint = 'Mixed — keep existing';
    } else if (enabled && text.trim().isEmpty) {
      hint = 'Leave blank to clear';
    }
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(
        color: enabled ? VellumPalette.textPrimary : VellumPalette.textSecondary,
      ),
    );
  }

  Widget _buildToggleField({
    required String label,
    required TextEditingController controller,
    required bool enabled,
    required bool mixed,
    required ValueChanged<bool> onToggle,
    TextInputAction textInputAction = TextInputAction.next,
  }) {
    return Row(
      children: [
        Checkbox(
          value: enabled,
          onChanged: (v) => onToggle(v ?? false),
          visualDensity: VisualDensity.compact,
        ),
        Expanded(
          child: TextField(
            controller: controller,
            textCapitalization: TextCapitalization.words,
            textInputAction: textInputAction,
            decoration: _fieldDecoration(
              label: label,
              enabled: enabled,
              mixed: mixed,
              text: controller.text,
            ),
            onChanged: (_) {
              if (!enabled) {
                onToggle(true);
              } else {
                setState(() {});
              }
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.books.length;
    final accent = Theme.of(context).colorScheme.primary;
    final onAccent = Theme.of(context).colorScheme.onPrimary;

    return AlertDialog(
      title: Text(
        'Edit $count ${count == 1 ? 'Book' : 'Books'}',
        style: vellumDisplayStyle.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Checked fields update all selected books. Unchecked fields keep existing values.',
                style: TextStyle(
                  color: VellumPalette.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 12),
              _buildToggleField(
                label: 'Author',
                controller: _authorController,
                enabled: _updateAuthor,
                mixed: _mixedAuthor,
                onToggle: (v) => setState(() => _updateAuthor = v),
              ),
              const SizedBox(height: 10),
              _buildToggleField(
                label: 'Narrator',
                controller: _narratorController,
                enabled: _updateNarrator,
                mixed: _mixedNarrator,
                onToggle: (v) => setState(() => _updateNarrator = v),
              ),
              const SizedBox(height: 10),
              _buildToggleField(
                label: 'Series',
                controller: _seriesNameController,
                enabled: _updateSeriesName,
                mixed: _mixedSeriesName,
                textInputAction: TextInputAction.done,
                onToggle: (v) => setState(() => _updateSeriesName = v),
              ),
              const SizedBox(height: 12),
              VellumCoverPickerRow(
                leading: Checkbox(
                  value: _updateCover,
                  onChanged: (v) => setState(() => _updateCover = v ?? false),
                  visualDensity: VisualDensity.compact,
                ),
                coverPath: _coverPath,
                isCleared: _updateCover && _coverPath == null,
                clearTooltip: 'Clear cover on selected books',
                onPick: () async {
                  final picked = await widget.onPickCover();
                  if (picked != null && mounted) {
                    setState(() {
                      _coverPath = picked;
                      _updateCover = true;
                    });
                  }
                },
                onClear: () => setState(() {
                  _coverPath = null;
                  _updateCover = true;
                }),
              ),
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                title: const Text(
                  'Auto-number Book #',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Assign sequential numbers in the order below.',
                  style: TextStyle(
                    color: VellumPalette.textSecondary,
                    fontSize: 12,
                  ),
                ),
                value: _autoNumber,
                onChanged: (v) => setState(() => _autoNumber = v ?? false),
              ),
              if (_autoNumber) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text(
                      'Start at',
                      style: TextStyle(
                        color: VellumPalette.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 72,
                      child: TextField(
                        controller: _startIndexController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        style: vellumTabularStyle.copyWith(
                          color: VellumPalette.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 190),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: VellumPalette.bg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: VellumPalette.hairline),
                    ),
                    child: ReorderableListView.builder(
                      shrinkWrap: true,
                      buildDefaultDragHandles: false,
                      itemCount: _orderedBooks.length,
                      onReorderItem: (oldIndex, newIndex) {
                        setState(() {
                          final moved = _orderedBooks.removeAt(oldIndex);
                          _orderedBooks.insert(newIndex, moved);
                        });
                      },
                      itemBuilder: (context, index) {
                        final book = _orderedBooks[index];
                        final number = _startNumber + index;
                        return ListTile(
                          key: ValueKey(book.id),
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                          ),
                          leading: Container(
                            width: 24,
                            height: 24,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: accent,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '$number',
                              style: vellumDisplayTabularStyle.copyWith(
                                color: onAccent,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                height: 1.0,
                              ),
                            ),
                          ),
                          title: Text(
                            book.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Move up',
                                iconSize: 18,
                                visualDensity: VisualDensity.compact,
                                onPressed: index > 0
                                    ? () => _moveBook(index, -1)
                                    : null,
                                icon: const Icon(Icons.arrow_upward_rounded),
                              ),
                              IconButton(
                                tooltip: 'Move down',
                                iconSize: 18,
                                visualDensity: VisualDensity.compact,
                                onPressed: index < _orderedBooks.length - 1
                                    ? () => _moveBook(index, 1)
                                    : null,
                                icon: const Icon(Icons.arrow_downward_rounded),
                              ),
                              ReorderableDragStartListener(
                                index: index,
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    size: 18,
                                    color: VellumPalette.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        VellumEditDialogActions(
          onReset: _confirmReset,
          onCancel: () => Navigator.of(context).pop(),
          onSave: _hasAnyUpdate ? _submit : null,
        ),
      ],
    );
  }
}
