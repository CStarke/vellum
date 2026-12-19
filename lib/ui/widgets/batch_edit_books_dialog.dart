import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../state/vellum_providers.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';
import 'edit_book_info_dialog.dart';
import 'metadata_edit_widgets.dart';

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

/// Opens the batch edit dialog for [selectedBooks], or the single-book editor
/// when there is only one, and applies any confirmed metadata changes or resets
/// via [LibraryController].
///
/// Returns `true` if changes were saved or reset, `false` if canceled.
Future<bool> runBatchEditFlow(
  BuildContext context,
  WidgetRef ref,
  List<Book> selectedBooks,
) async {
  if (selectedBooks.isEmpty) return false;
  if (selectedBooks.length == 1) {
    return runEditBookInfoFlow(context, ref, selectedBooks.single);
  }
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

/// One text field of the batch editor. Only a field that was changed gets
/// saved, so books keep their own values otherwise.
class _BatchField {
  _BatchField(List<Book> books, String? Function(Book) pick) {
    final values = {for (final b in books) pick(b)?.trim() ?? ''};
    mixed = values.length > 1;
    original = mixed ? '' : (values.firstOrNull ?? '');
    controller = TextEditingController(text: original);
  }

  late final String original;

  /// The selected books have different values.
  late final bool mixed;
  late final TextEditingController controller;

  /// A mixed field starts out blank, so emptying it has to be explicit.
  bool cleared = false;

  bool get changed {
    final text = controller.text.trim();
    return text != original || (mixed && cleared);
  }

  String? get hint {
    if (changed) return 'Will be removed';
    return mixed ? 'Multiple values' : null;
  }

  void undo() {
    cleared = false;
    controller.text = original;
  }
}

class _BatchEditBooksDialogState extends State<BatchEditBooksDialog> {
  late final _author = _BatchField(widget.books, (b) => b.author);
  late final _narrator = _BatchField(widget.books, (b) => b.narrator);
  late final _series = _BatchField(widget.books, (b) => b.seriesName);
  final _startIndexController = TextEditingController(text: '1');

  late final String? _originalCover;
  late final bool _mixedCovers;
  late String? _coverPath;
  bool _coverChanged = false;

  bool _autoNumber = false;
  late final List<Book> _orderedBooks = List.of(widget.books);

  @override
  void initState() {
    super.initState();
    final covers = {for (final b in widget.books) b.coverPath ?? ''};
    _mixedCovers = covers.length > 1;
    final shared = _mixedCovers ? '' : (covers.firstOrNull ?? '');
    _originalCover = shared.isEmpty ? null : shared;
    _coverPath = _originalCover;
  }

  @override
  void dispose() {
    for (final field in [_author, _narrator, _series]) {
      field.controller.dispose();
    }
    _startIndexController.dispose();
    super.dispose();
  }

  int get _startNumber {
    final parsed = int.tryParse(_startIndexController.text);
    if (parsed == null || parsed < 1) return 1;
    return parsed;
  }

  bool get _hasAnyUpdate =>
      _author.changed ||
      _narrator.changed ||
      _series.changed ||
      _coverChanged ||
      _autoNumber;

  void _setCover(String? path, {required bool changed}) => setState(() {
        _coverPath = path;
        _coverChanged = changed;
      });

  Future<void> _confirmReset() async {
    final count = widget.books.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset $count books?'),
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
        updateAuthor: _author.changed,
        author: _author.controller.text,
        updateNarrator: _narrator.changed,
        narrator: _narrator.controller.text,
        updateSeriesName: _series.changed,
        seriesName: _series.controller.text,
        updateCover: _coverChanged,
        coverPath: _coverPath,
        seriesIndicesByBookId: indices,
      ),
    );
  }

  Widget _buildField(
    String label,
    _BatchField field, {
    TextInputAction textInputAction = TextInputAction.next,
  }) {
    final hint = field.hint;
    final (tooltip, icon, action) = field.changed
        ? ('Undo', Icons.undo_rounded, field.undo)
        : ('Remove from all books', Icons.close_rounded, () {
            field.cleared = true;
          });
    return TextField(
      controller: field.controller,
      textCapitalization: TextCapitalization.words,
      textInputAction: textInputAction,
      onChanged: (_) => setState(() => field.cleared = false),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        floatingLabelBehavior:
            hint == null ? null : FloatingLabelBehavior.always,
        suffixIconConstraints:
            const BoxConstraints.tightFor(width: 38, height: 36),
        suffixIcon: field.changed || field.mixed
            ? IconButton(
                tooltip: tooltip,
                padding: EdgeInsets.zero,
                onPressed: () => setState(action),
                color: VellumPalette.textSecondary,
                icon: Icon(icon, size: 18),
              )
            : null,
      ),
    );
  }

  Widget _buildNumbering(Color accent) {
    const rowHeight = 44.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        ConstrainedBox(
          // The half row shows there is more to scroll to.
          constraints: const BoxConstraints(maxHeight: rowHeight * 4.5),
          child: Material(
            color: VellumPalette.bg,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(vellumCornerRadius),
              side: const BorderSide(color: VellumPalette.hairline),
            ),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              itemExtent: rowHeight,
              itemCount: _orderedBooks.length,
              onReorderItem: (oldIndex, newIndex) => setState(() {
                final moved = _orderedBooks.removeAt(oldIndex);
                _orderedBooks.insert(newIndex, moved);
              }),
              itemBuilder: (context, index) {
                final book = _orderedBooks[index];
                return Row(
                  key: ValueKey(book.id),
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${_startNumber + index}',
                        textAlign: TextAlign.center,
                        style: vellumTabularStyle.copyWith(
                          color: accent,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        book.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          color: VellumPalette.textPrimary,
                        ),
                      ),
                    ),
                    ReorderableDragStartListener(
                      index: index,
                      child: const MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: SizedBox(
                          width: 44,
                          height: rowHeight,
                          child: Icon(
                            Icons.drag_handle_rounded,
                            size: 20,
                            color: VellumPalette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: vellumEditFieldGap),
        Row(
          children: [
            const Text(
              'Start at',
              style: TextStyle(
                color: VellumPalette.textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 72,
              child: TextField(
                controller: _startIndexController,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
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
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.books.length;
    final accent = Theme.of(context).colorScheme.primary;

    return AlertDialog(
      insetPadding: vellumEditDialogInset,
      contentPadding: vellumEditDialogPadding,
      title: Text(
        'Edit $count Books',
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
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  VellumCoverTile(
                    coverPath: _coverPath,
                    changed: _coverChanged,
                    mixed: _mixedCovers,
                    onPick: () async {
                      final picked = await widget.onPickCover();
                      if (picked != null && mounted) {
                        _setCover(picked, changed: true);
                      }
                    },
                    onClear: () => _setCover(null, changed: true),
                    onUndo: () => _setCover(_originalCover, changed: false),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        _buildField('Author', _author),
                        const SizedBox(height: vellumEditFieldGap),
                        _buildField('Narrator', _narrator),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: vellumEditFieldGap),
              _buildField(
                'Series',
                _series,
                textInputAction: TextInputAction.done,
              ),
              const SizedBox(height: 4),
              MergeSemantics(
                child: InkWell(
                  borderRadius: BorderRadius.circular(vellumCornerRadius),
                  onTap: () => setState(() => _autoNumber = !_autoNumber),
                  child: Row(
                    children: [
                      const SizedBox(width: 2),
                      const Expanded(
                        child: Text(
                          'Number in order',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: VellumPalette.textPrimary,
                          ),
                        ),
                      ),
                      Switch(
                        value: _autoNumber,
                        // The default off colors vanish on the dialog.
                        inactiveThumbColor: VellumPalette.textSecondary,
                        trackOutlineColor: WidgetStateProperty.resolveWith(
                          (states) => states.contains(WidgetState.selected)
                              ? Colors.transparent
                              : VellumPalette.textMuted,
                        ),
                        onChanged: (v) => setState(() => _autoNumber = v),
                      ),
                    ],
                  ),
                ),
              ),
              if (_autoNumber) _buildNumbering(accent),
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
