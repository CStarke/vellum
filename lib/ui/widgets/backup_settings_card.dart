import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/debug_log.dart';
import '../../features/backup/backup_file.dart';
import '../../features/backup/backup_service.dart';
import '../../state/backup_controller.dart';
import '../theme/vellum_theme.dart';

const _subtitleStyle = TextStyle(
  color: VellumPalette.textSecondary,
  fontSize: 12,
  height: 1.35,
);

String _count(int n, String singular) => '$n $singular${n == 1 ? '' : 's'}';

/// Export / import buttons for the Settings screen.
class BackupSettingsButtons extends ConsumerStatefulWidget {
  const BackupSettingsButtons({super.key});

  @override
  ConsumerState<BackupSettingsButtons> createState() =>
      _BackupSettingsButtonsState();
}

class _BackupSettingsButtonsState extends ConsumerState<BackupSettingsButtons> {
  bool _busy = false;

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _run(String name, Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on BackupException catch (e) {
      vlog('backup', '$name refused', e);
      _showMessage(e.message);
    } catch (e) {
      vlog('backup', '$name failed', e);
      _showMessage('$name failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final export = await ref.read(backupControllerProvider).exportToFile();
    if (export == null) return;
    final skipped = export.skippedCovers;
    _showMessage(
      'Backup saved with ${_count(export.bookCount, 'book')}'
      '${skipped == 0 ? '' : '. ${_count(skipped, 'cover')} could not be included'}',
    );
  }

  Future<void> _import() async {
    final controller = ref.read(backupControllerProvider);
    final data = await controller.pickBackup();
    if (data == null) return;
    final plan = await controller.preview(data);
    if (!mounted) return;
    final restoreSettings = await showDialog<bool>(
      context: context,
      builder: (_) => RestorePreviewDialog(data: data, plan: plan),
    );
    if (restoreSettings == null) return;
    final done =
        await controller.restore(data, restoreSettings: restoreSettings);
    final parts = [
      if (done.states.isNotEmpty) _count(done.states.length, 'position'),
      if (done.bookmarks.isNotEmpty) _count(done.bookmarks.length, 'bookmark'),
      if (done.edits.isNotEmpty) _count(done.edits.length, 'book edit'),
      if (restoreSettings) 'settings',
    ];
    _showMessage(
      parts.isEmpty ? 'Already up to date' : 'Imported ${parts.join(', ')}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CardActionButton(
              icon: Icons.vertical_align_top_rounded,
              label: 'Export data',
              onTap: _busy ? null : () => _run('Export', _export),
            ),
          ),
          const VerticalDivider(width: 1, indent: 5, color: VellumPalette.hairline),
          Expanded(
            child: CardActionButton(
              icon: Icons.vertical_align_bottom_rounded,
              label: 'Import data',
              onTap: _busy ? null : () => _run('Import', _import),
            ),
          ),
        ],
      ),
    );
  }
}

/// A tappable section of a settings card, filling its space edge to edge.
class CardActionButton extends StatelessWidget {
  const CardActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color =
        onTap == null ? VellumPalette.textMuted : VellumPalette.textPrimary;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 18),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows what an import would change. Pops with whether to restore settings
/// too, or null if cancelled.
class RestorePreviewDialog extends StatefulWidget {
  const RestorePreviewDialog({
    super.key,
    required this.data,
    required this.plan,
  });

  final BackupData data;
  final RestorePlan plan;

  @override
  State<RestorePreviewDialog> createState() => _RestorePreviewDialogState();
}

class _RestorePreviewDialogState extends State<RestorePreviewDialog> {
  bool _restoreSettings = false;

  Widget _line(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text),
      );

  List<Widget> _titles(String heading, String hint, List<String> titles) => [
        const SizedBox(height: 14),
        Text(
          '$heading (${titles.length})',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        Text(hint, style: _subtitleStyle),
        const SizedBox(height: 4),
        for (final title in titles)
          Text('• $title', style: const TextStyle(fontSize: 13)),
      ];

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final date = MaterialLocalizations.of(context).formatMediumDate(
      DateTime.fromMillisecondsSinceEpoch(widget.data.exportedAtMs),
    );
    return AlertDialog(
      title: Text(
        'Import backup?',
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
              Text('Made on $date', style: _subtitleStyle),
              const SizedBox(height: 10),
              _line(
                '${plan.matches.length} of '
                '${_count(widget.data.books.length, 'book')} found on this device',
              ),
              if (plan.states.isNotEmpty)
                _line('${_count(plan.states.length, 'position')} to update'),
              if (plan.bookmarks.isNotEmpty)
                _line('${_count(plan.bookmarks.length, 'bookmark')} to add'),
              if (plan.edits.isNotEmpty)
                _line('${_count(plan.edits.length, 'book edit')} to restore'),
              if (plan.keptLocalProgress > 0)
                _line(
                  '${_count(plan.keptLocalProgress, 'book')} already up to date here',
                ),
              if (!plan.hasLibraryChanges)
                _line('No library changes to import.'),
              if (plan.notFound.isNotEmpty)
                ..._titles(
                  'Not found',
                  'Add these books and scan, then import this file again.',
                  plan.notFound,
                ),
              if (plan.unclear.isNotEmpty)
                ..._titles(
                  'Skipped',
                  'These match more than one book, so Vellum won\'t guess.',
                  plan.unclear,
                ),
              const SizedBox(height: 10),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Also restore settings'),
                subtitle: const Text(
                  'Replaces skip lengths, colors, library view, and party name.',
                  style: _subtitleStyle,
                ),
                value: _restoreSettings,
                onChanged: (v) => setState(() => _restoreSettings = v ?? false),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: plan.hasLibraryChanges || _restoreSettings
              ? () => Navigator.of(context).pop(_restoreSettings)
              : null,
          child: const Text('Import'),
        ),
      ],
    );
  }
}
