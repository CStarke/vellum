import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/debug_log.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/skip_arrow_icon.dart';
import '../widgets/vellum_numeric_field.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final roots = ref.watch(libraryRootsProvider).value ?? const [];
    final scanStatus = ref.watch(scanStatusProvider);
    final controller = ref.read(libraryControllerProvider);
    final accent = Theme.of(context).colorScheme.primary;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Settings',
          style: vellumDisplayStyle.copyWith(
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          const _SectionHeader('SKIP INTERVALS'),
          _SettingsCard(
            padding: const EdgeInsets.all(16),
            child: _SkipIntervalsRow(
              skipBackSeconds: settings.skipBackSeconds,
              skipForwardSeconds: settings.skipForwardSeconds,
              onBackChanged: (sec) => ref
                  .read(settingsProvider.notifier)
                  .patch((s) => s.copyWith(skipBackSeconds: sec)),
              onForwardChanged: (sec) => ref
                  .read(settingsProvider.notifier)
                  .patch((s) => s.copyWith(skipForwardSeconds: sec)),
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeader('LIBRARY FOLDERS'),
          _SettingsCard(
            child: Column(
              children: [
                if (roots.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No folders added yet.',
                      style: TextStyle(color: VellumPalette.textSecondary),
                    ),
                  )
                else
                  for (var i = 0; i < roots.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, color: VellumPalette.hairline),
                    ListTile(
                      leading: Icon(Icons.folder_rounded, color: accent),
                      title: Text(roots[i].label),
                      subtitle: Text(
                        roots[i].path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: VellumPalette.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      trailing: IconButton(
                        tooltip: 'Remove folder',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () =>
                            controller.removeLibraryRoot(roots[i].id),
                      ),
                    ),
                  ],
                const Divider(height: 1, color: VellumPalette.hairline),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: controller.pickAndAddLibraryFolder,
                          icon: const Icon(Icons.create_new_folder_outlined,
                              size: 18),
                          label: const Text('Add Folder'),
                        ),
                      ),
                      if (roots.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: scanStatus.isScanning
                                ? null
                                : controller.rescanAll,
                            icon: scanStatus.isScanning
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: accent,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(
                              scanStatus.isScanning ? 'Scanning…' : 'Rescan All',
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1, color: VellumPalette.hairline),
                SwitchListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 10),
                  title: const Text('Clean series prefixes in titles'),
                  subtitle: const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Text(
                      'Separates series prefixes into a badge without editing files. Rescan after changing.',
                      style: TextStyle(
                        color: VellumPalette.textSecondary,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                  value: settings.cleanAlbumPrefixes,
                  onChanged: (val) => ref
                      .read(settingsProvider.notifier)
                      .patch((s) => s.copyWith(cleanAlbumPrefixes: val)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeader('ACCENT COLOR'),
          _SettingsCard(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: VellumPalette.accents.entries.map((entry) {
                final selected =
                    VellumPalette.normalizeAccentKey(settings.accentPreset) ==
                        entry.key;
                return Expanded(
                  child: Center(
                    child: Semantics(
                      button: true,
                      selected: selected,
                      label: entry.key,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: InkResponse(
                          radius: 24,
                          onTap: () => ref.read(settingsProvider.notifier).patch(
                                (s) => s.copyWith(accentPreset: entry.key),
                              ),
                          child: Center(
                            child: Container(
                              width: 38,
                              height: 38,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: selected
                                      ? VellumPalette.textPrimary
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: entry.value,
                                  shape: BoxShape.circle,
                                ),
                                child: selected
                                    ? const Center(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            shape: BoxShape.circle,
                                          ),
                                          child: SizedBox(width: 6, height: 6),
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeader('LISTENING PARTY'),
          _SettingsCard(
            padding: const EdgeInsets.all(16),
            child: _GroupListeningSettingsCard(
              listenerName: settings.listenerName,
              relayUrl: settings.groupRelayUrl ?? '',
              onSaveName: (name) => ref
                  .read(settingsProvider.notifier)
                  .patch((s) => s.copyWith(listenerName: name)),
              onSaveRelayUrl: (url) => ref
                  .read(settingsProvider.notifier)
                  .patch((s) => s.copyWith(
                        groupRelayUrl: url,
                        clearGroupRelayUrl: url.trim().isEmpty,
                      )),
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeader('TROUBLESHOOTING'),
          _SettingsCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('Copy debug log'),
              subtitle: const Text(
                'Recent connection, scan and playback events. Stays on this device until you paste it somewhere.',
                style: TextStyle(
                  color: VellumPalette.textSecondary,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
              onTap: () async {
                final log = DebugLog.instance.export();
                await Clipboard.setData(ClipboardData(text: log));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      log.isEmpty
                          ? 'Debug log is empty'
                          : 'Copied ${DebugLog.instance.entries.length} log entries',
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupListeningSettingsCard extends StatefulWidget {
  const _GroupListeningSettingsCard({
    required this.listenerName,
    required this.relayUrl,
    required this.onSaveName,
    required this.onSaveRelayUrl,
  });

  final String listenerName;
  final String relayUrl;
  final ValueChanged<String> onSaveName;
  final ValueChanged<String> onSaveRelayUrl;

  @override
  State<_GroupListeningSettingsCard> createState() =>
      _GroupListeningSettingsCardState();
}

class _GroupListeningSettingsCardState
    extends State<_GroupListeningSettingsCard> {
  late final TextEditingController _nameController;
  late final TextEditingController _relayController;
  late final FocusNode _nameFocus;
  late final FocusNode _relayFocus;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.listenerName);
    _relayController = TextEditingController(text: widget.relayUrl);
    _nameFocus = FocusNode()
      ..addListener(() {
        if (!_nameFocus.hasFocus) _commitName();
      });
    _relayFocus = FocusNode()
      ..addListener(() {
        if (!_relayFocus.hasFocus) _commitRelay();
      });
  }

  @override
  void didUpdateWidget(covariant _GroupListeningSettingsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_nameFocus.hasFocus && _nameController.text != widget.listenerName) {
      _nameController.text = widget.listenerName;
    }
    if (!_relayFocus.hasFocus && _relayController.text != widget.relayUrl) {
      _relayController.text = widget.relayUrl;
    }
  }

  void _commitName() {
    final trimmed = _nameController.text.trim();
    final effective = trimmed.isEmpty ? 'Listener' : trimmed;
    if (_nameController.text != effective) {
      _nameController.text = effective;
    }
    if (effective != widget.listenerName) {
      widget.onSaveName(effective);
    }
  }

  void _commitRelay() {
    final trimmed = _relayController.text.trim();
    if (trimmed != widget.relayUrl) {
      widget.onSaveRelayUrl(trimmed);
    }
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _relayFocus.dispose();
    _nameController.dispose();
    _relayController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _nameController,
          focusNode: _nameFocus,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _commitName(),
          decoration: const InputDecoration(
            labelText: 'Display name',
            hintText: 'Listener',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _relayController,
          focusNode: _relayFocus,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _commitRelay(),
          decoration: const InputDecoration(
            labelText: 'Sync relay URL',
            hintText: 'https://vellum-sync-relay.<you>.workers.dev',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Shown to friends in your listening party. Paste your Cloudflare Worker or local LAN relay URL once deployed.',
          style: TextStyle(
            color: VellumPalette.textSecondary,
            fontSize: 12,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.child,
    this.padding,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: VellumPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: VellumPalette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: vellumDisplayStyle.copyWith(
          color: VellumPalette.textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.3,
        ),
      ),
    );
  }
}

class _SkipIntervalsRow extends StatefulWidget {
  const _SkipIntervalsRow({
    required this.skipBackSeconds,
    required this.skipForwardSeconds,
    required this.onBackChanged,
    required this.onForwardChanged,
  });

  final int skipBackSeconds;
  final int skipForwardSeconds;
  final ValueChanged<int> onBackChanged;
  final ValueChanged<int> onForwardChanged;

  @override
  State<_SkipIntervalsRow> createState() => _SkipIntervalsRowState();
}

class _NumericFieldBinding {
  _NumericFieldBinding({
    required int initialValue,
    required this.min,
    required this.max,
    required this.onSave,
  })  : _savedValue = initialValue,
        controller = TextEditingController(text: initialValue.toString()) {
    focusNode = FocusNode()..addListener(_onFocusChange);
  }

  final int min;
  final int max;
  final ValueChanged<int> onSave;
  final TextEditingController controller;
  late final FocusNode focusNode;
  int _savedValue;

  void syncFromWidget(int latestValue) {
    _savedValue = latestValue;
    if (!focusNode.hasFocus && int.tryParse(controller.text) != latestValue) {
      controller.text = latestValue.toString();
    }
  }

  void _onFocusChange() {
    if (!focusNode.hasFocus) {
      commit();
    }
  }

  void handleChanged(String raw) {
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < min) return;
    final clamped = parsed.clamp(min, max);
    _savedValue = clamped;
    onSave(clamped);
  }

  void commit() {
    final parsed = int.tryParse(controller.text);
    final valid =
        (parsed == null || parsed < min) ? _savedValue : parsed.clamp(min, max);
    final normalized = valid.toString();
    if (controller.text != normalized) {
      controller.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: normalized.length),
      );
    }
    if (valid != _savedValue) {
      _savedValue = valid;
      onSave(valid);
    }
  }

  void dispose() {
    focusNode.dispose();
    controller.dispose();
  }
}

class _SkipIntervalsRowState extends State<_SkipIntervalsRow> {
  late final _NumericFieldBinding _back;
  late final _NumericFieldBinding _forward;

  @override
  void initState() {
    super.initState();
    _back = _NumericFieldBinding(
      initialValue: widget.skipBackSeconds,
      min: 1,
      max: 999,
      onSave: (sec) => widget.onBackChanged(sec),
    );
    _forward = _NumericFieldBinding(
      initialValue: widget.skipForwardSeconds,
      min: 1,
      max: 999,
      onSave: (sec) => widget.onForwardChanged(sec),
    );
  }

  @override
  void didUpdateWidget(covariant _SkipIntervalsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _back.syncFromWidget(widget.skipBackSeconds);
    _forward.syncFromWidget(widget.skipForwardSeconds);
  }

  @override
  void dispose() {
    _back.dispose();
    _forward.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: VellumNumericField(
            label: 'Skip Back',
            leading: const SkipArrowIcon(
              isForward: false,
              size: 16,
              color: VellumPalette.textSecondary,
            ),
            suffixText: 'sec',
            controller: _back.controller,
            focusNode: _back.focusNode,
            onChanged: _back.handleChanged,
            onSubmitted: _back.commit,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: VellumNumericField(
            label: 'Skip Forward',
            leading: const SkipArrowIcon(
              isForward: true,
              size: 16,
              color: VellumPalette.textSecondary,
            ),
            suffixText: 'sec',
            controller: _forward.controller,
            focusNode: _forward.focusNode,
            onChanged: _forward.handleChanged,
            onSubmitted: _forward.commit,
          ),
        ),
      ],
    );
  }
}
