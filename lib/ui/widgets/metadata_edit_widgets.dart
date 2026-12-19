import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';

/// Tappable cover for the single-book and batch edit dialogs. Sized to stand
/// beside two stacked text fields.
class VellumCoverTile extends StatelessWidget {
  const VellumCoverTile({
    super.key,
    required this.coverPath,
    required this.onPick,
    required this.onClear,
    required this.onUndo,
    this.changed = false,
    this.mixed = false,
  });

  final String? coverPath;

  /// Whether the cover differs from the saved one, which offers undo.
  final bool changed;

  /// The selected books have different covers.
  final bool mixed;
  final VoidCallback onPick;
  final VoidCallback onClear;
  final VoidCallback onUndo;

  static double _sizeFor(BuildContext context) {
    final density = Theme.of(context).visualDensity.baseSizeAdjustment.dy;
    final twoFields = 2 * (52 + density) + vellumEditFieldGap;
    // Leaves the fields enough room on narrow phones.
    return math.min(twoFields, MediaQuery.sizeOf(context).width * 0.3);
  }

  @override
  Widget build(BuildContext context) {
    final size = _sizeFor(context);
    final path = coverPath;
    final showMixed = mixed && !changed;
    final (icon, label) = showMixed
        ? (Icons.collections_outlined, 'Multiple covers')
        : (Icons.add_photo_alternate_outlined, 'Add cover');
    final placeholder = Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 26, color: VellumPalette.textSecondary),
          const SizedBox(height: 4),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: VellumPalette.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            button: true,
            label: showMixed || path == null ? null : 'Change cover',
            child: Material(
              color: VellumPalette.bg,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(vellumCornerRadius),
                side: const BorderSide(color: VellumPalette.hairline),
              ),
              child: InkWell(
                onTap: onPick,
                child: path == null || showMixed
                    ? placeholder
                    : Ink.image(
                        image: ResizeImage(FileImage(File(path)), width: 360),
                        fit: BoxFit.cover,
                        onImageError: (_, _) {},
                      ),
              ),
            ),
          ),
          if (changed || showMixed || path != null)
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: changed
                    ? 'Undo cover change'
                    : showMixed
                        ? 'Remove all covers'
                        : 'Remove cover',
                onPressed: changed ? onUndo : onClear,
                padding: const EdgeInsets.all(6),
                constraints: const BoxConstraints(),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0xCC1A130E),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      changed ? Icons.undo_rounded : Icons.close_rounded,
                      size: 15,
                      color: VellumPalette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Space between stacked fields in the edit dialogs.
const double vellumEditFieldGap = 10;

/// Wider than the default so fields have room beside the cover on phones.
const EdgeInsets vellumEditDialogInset =
    EdgeInsets.symmetric(horizontal: 20, vertical: 24);
const EdgeInsets vellumEditDialogPadding = EdgeInsets.fromLTRB(20, 16, 20, 20);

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
