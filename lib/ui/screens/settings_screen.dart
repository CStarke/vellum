import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final roots = ref.watch(libraryRootsProvider).value ?? const [];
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
              onBackChanged: (sec) {
                final latest =
                    ref.read(settingsProvider).value ?? settings;
                ref.read(settingsProvider.notifier).updateSettings(
                      latest.copyWith(skipBackSeconds: sec),
                    );
              },
              onForwardChanged: (sec) {
                final latest =
                    ref.read(settingsProvider).value ?? settings;
                ref.read(settingsProvider.notifier).updateSettings(
                      latest.copyWith(skipForwardSeconds: sec),
                    );
              },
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
                            onPressed: controller.rescanAll,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Rescan All'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1, color: VellumPalette.hairline),
                SwitchListTile(
                  title: const Text('Clean series prefixes in titles'),
                  subtitle: const Text(
                    'Separates series prefixes into a badge without editing files. Rescan after changing.',
                    style: TextStyle(
                      color: VellumPalette.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  value: settings.cleanAlbumPrefixes,
                  onChanged: (val) async {
                    await ref.read(settingsProvider.notifier).updateSettings(
                          settings.copyWith(cleanAlbumPrefixes: val),
                        );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const _SectionHeader('ACCENT COLOR'),
          _SettingsCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: VellumPalette.accents.entries.map((entry) {
                final selected =
                    VellumPalette.normalizeAccentKey(settings.accentPreset) ==
                        entry.key;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: entry.key,
                  child: Container(
                    width: 42,
                    height: 42,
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
                    child: Material(
                      color: entry.value,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () {
                          ref.read(settingsProvider.notifier).updateSettings(
                                settings.copyWith(accentPreset: entry.key),
                              );
                        },
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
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
        style: const TextStyle(
          color: VellumPalette.textMuted,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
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

class _SkipIntervalsRowState extends State<_SkipIntervalsRow> {
  late final TextEditingController _backController;
  late final TextEditingController _forwardController;
  late final FocusNode _backFocus;
  late final FocusNode _forwardFocus;

  @override
  void initState() {
    super.initState();
    _backController =
        TextEditingController(text: widget.skipBackSeconds.toString());
    _forwardController =
        TextEditingController(text: widget.skipForwardSeconds.toString());
    _backFocus = FocusNode()..addListener(() => _onFocusChange(isForward: false));
    _forwardFocus = FocusNode()
      ..addListener(() => _onFocusChange(isForward: true));
  }

  @override
  void didUpdateWidget(covariant _SkipIntervalsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_backFocus.hasFocus &&
        int.tryParse(_backController.text) != widget.skipBackSeconds) {
      _backController.text = widget.skipBackSeconds.toString();
    }
    if (!_forwardFocus.hasFocus &&
        int.tryParse(_forwardController.text) != widget.skipForwardSeconds) {
      _forwardController.text = widget.skipForwardSeconds.toString();
    }
  }

  @override
  void dispose() {
    _backFocus.dispose();
    _forwardFocus.dispose();
    _backController.dispose();
    _forwardController.dispose();
    super.dispose();
  }

  void _onFocusChange({required bool isForward}) {
    final focus = isForward ? _forwardFocus : _backFocus;
    if (!focus.hasFocus) {
      _commitField(isForward: isForward);
    }
  }

  void _handleChanged(String raw, {required bool isForward}) {
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 1) return;
    final clamped = parsed.clamp(1, 999);
    if (isForward) {
      widget.onForwardChanged(clamped);
    } else {
      widget.onBackChanged(clamped);
    }
  }

  void _commitField({required bool isForward}) {
    final controller = isForward ? _forwardController : _backController;
    final currentSaved =
        isForward ? widget.skipForwardSeconds : widget.skipBackSeconds;
    final parsed = int.tryParse(controller.text);
    final valid =
        (parsed == null || parsed < 1) ? currentSaved : parsed.clamp(1, 999);
    final normalized = valid.toString();
    if (controller.text != normalized) {
      controller.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: normalized.length),
      );
    }
    if (valid != currentSaved) {
      if (isForward) {
        widget.onForwardChanged(valid);
      } else {
        widget.onBackChanged(valid);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _SkipSecondsField(
            label: 'Skip Back',
            icon: Icons.replay_rounded,
            controller: _backController,
            focusNode: _backFocus,
            onChanged: (val) => _handleChanged(val, isForward: false),
            onSubmitted: () => _commitField(isForward: false),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _SkipSecondsField(
            label: 'Skip Forward',
            icon: Icons.rotate_right_rounded,
            controller: _forwardController,
            focusNode: _forwardFocus,
            onChanged: (val) => _handleChanged(val, isForward: true),
            onSubmitted: () => _commitField(isForward: true),
          ),
        ),
      ],
    );
  }
}

class _SkipSecondsField extends StatelessWidget {
  const _SkipSecondsField({
    required this.label,
    required this.icon,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
  });

  final String label;
  final IconData icon;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: VellumPalette.textSecondary),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: VellumPalette.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(3),
          ],
          style: vellumTabularStyle.copyWith(
            color: VellumPalette.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          onChanged: onChanged,
          onSubmitted: (_) => onSubmitted(),
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          decoration: InputDecoration(
            filled: true,
            fillColor: VellumPalette.bg,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            suffixText: 'sec',
            suffixStyle: const TextStyle(
              color: VellumPalette.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: VellumPalette.hairline),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: accent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
