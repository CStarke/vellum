import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../state/vellum_providers.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';

Future<void> showPlaybackSpeedSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _PlaybackSpeedSheet(),
  );
}

class _PlaybackSpeedSheet extends ConsumerStatefulWidget {
  const _PlaybackSpeedSheet();

  @override
  ConsumerState<_PlaybackSpeedSheet> createState() =>
      _PlaybackSpeedSheetState();
}

class _PlaybackSpeedSheetState extends ConsumerState<_PlaybackSpeedSheet> {
  static const _presetsRow1 = <double>[0.8, 1.0, 1.25, 1.5];
  static const _presetsRow2 = <double>[1.75, 2.0, 2.5, 3.0];

  double? _draftSpeed;
  double? _lastSentSpeed;
  double? _preDragSpeed;
  bool _isDragging = false;

  void _applySpeed(double speed, {bool updateDraft = false}) {
    final normalized = normalizePlaybackSpeed(speed);
    if (updateDraft) {
      setState(() => _draftSpeed = normalized);
    }
    if (_lastSentSpeed != normalized) {
      _lastSentSpeed = normalized;
      unawaited(ref.read(audioHandlerProvider).setPlaybackSpeed(normalized));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<double>(
      playbackSnapshotProvider.select((s) => s.value?.playbackSpeed ?? 1.0),
      (_, next) {
        if (!_isDragging &&
            _draftSpeed != null &&
            (normalizePlaybackSpeed(next) - _draftSpeed!).abs() < 0.001) {
          setState(() => _draftSpeed = null);
        }
      },
    );
    final playback = ref.watch(
      playbackSnapshotProvider.select(
        (s) => (
          speed: s.value?.playbackSpeed ?? 1.0,
          remainingMs: s.value == null
              ? 0
              : (s.value!.totalDurationMs - s.value!.globalPositionMs)
                  .clamp(0, 1 << 30),
        ),
      ),
    );
    final displaySpeed = normalizePlaybackSpeed(_draftSpeed ?? playback.speed);
    final selectedChipSpeed = _isDragging ? null : displaySpeed;
    // Freeze normal-vs-custom styling during a drag so crossing 1.0x mid-scrub
    // doesn't flash the card highlight or Reset button until release.
    final isNormal =
        (_isDragging ? (_preDragSpeed ?? displaySpeed) : displaySpeed) == 1.0;
    final accent = Theme.of(context).colorScheme.primary;
    final adjustedRemainingMs = (playback.remainingMs / displaySpeed).round();

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: VellumSheetHandle()),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(Icons.speed_rounded, color: accent, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Playback Speed',
                      style: vellumDisplayStyle.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Visibility(
                    visible: !isNormal,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: TextButton(
                      onPressed: () {
                        setState(() => _draftSpeed = null);
                        _applySpeed(1.0);
                      },
                      child: const Text('Reset'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: isNormal
                      ? VellumPalette.surfaceElevated
                      : accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(vellumCornerRadius),
                  border: Border.all(
                    color: isNormal
                        ? VellumPalette.hairline
                        : accent.withValues(alpha: 0.38),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            formatPlaybackSpeed(displaySpeed),
                            style: vellumTabularStyle.copyWith(
                              color: VellumPalette.textPrimary,
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            playback.remainingMs > 0
                                ? '${formatHumanRemaining(adjustedRemainingMs)} in book at ${formatPlaybackSpeed(displaySpeed)}'
                                : (isNormal ? 'Normal speed' : 'Per-book speed saved'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: VellumPalette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton.outlined(
                      tooltip: 'Slower (-0.05x)',
                      onPressed: displaySpeed <= minPlaybackSpeed
                          ? null
                          : () {
                              setState(() => _draftSpeed = null);
                              _applySpeed(displaySpeed - 0.05);
                            },
                      style: IconButton.styleFrom(
                        side: const BorderSide(color: VellumPalette.hairline),
                      ),
                      icon: const Icon(Icons.remove_rounded, size: 18),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Faster (+0.05x)',
                      onPressed: displaySpeed >= maxPlaybackSpeed
                          ? null
                          : () {
                              setState(() => _draftSpeed = null);
                              _applySpeed(displaySpeed + 0.05);
                            },
                      style: IconButton.styleFrom(
                        side: const BorderSide(color: VellumPalette.hairline),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Slider(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                value: displaySpeed,
                min: minPlaybackSpeed,
                max: maxPlaybackSpeed,
                divisions: 50,
                label: formatPlaybackSpeed(displaySpeed),
                onChangeStart: (_) => setState(() {
                  _isDragging = true;
                  _preDragSpeed = displaySpeed;
                }),
                onChanged: (v) => _applySpeed(v, updateDraft: true),
                onChangeEnd: (v) {
                  final normalized = normalizePlaybackSpeed(v);
                  setState(() {
                    _isDragging = false;
                    _preDragSpeed = null;
                    _draftSpeed = normalized;
                  });
                  _applySpeed(normalized);
                },
              ),
              const _SpeedScaleLabels(horizontalInset: 6),
              const SizedBox(height: 14),
              _buildPresetRow(_presetsRow1, selectedChipSpeed, accent),
              const SizedBox(height: 8),
              _buildPresetRow(_presetsRow2, selectedChipSpeed, accent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPresetRow(
    List<double> presets,
    double? selectedSpeed,
    Color accent,
  ) {
    return Row(
      children: [
        for (var i = 0; i < presets.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _SpeedPresetChip(
              label: formatPlaybackSpeed(presets[i]),
              selected: selectedSpeed != null &&
                  (presets[i] - selectedSpeed).abs() < 0.01,
              accent: accent,
              onTap: () {
                setState(() => _draftSpeed = null);
                _applySpeed(presets[i]);
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _SpeedScaleLabels extends StatelessWidget {
  const _SpeedScaleLabels({required this.horizontalInset});

  final double horizontalInset;

  static const _interiorTicks = <double>[1.0, 2.0];

  @override
  Widget build(BuildContext context) {
    final style = vellumTabularStyle.copyWith(
      color: VellumPalette.textMuted,
      fontSize: 11.5,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth =
            (constraints.maxWidth - horizontalInset * 2).clamp(0.0, double.infinity);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalInset),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('0.5x', style: style),
                  Text('3.0x', style: style),
                ],
              ),
            ),
            for (final speed in _interiorTicks)
              Positioned(
                left: horizontalInset +
                    ((speed - minPlaybackSpeed) /
                            (maxPlaybackSpeed - minPlaybackSpeed)) *
                        trackWidth,
                child: FractionalTranslation(
                  translation: const Offset(-0.5, 0),
                  child: Text(formatPlaybackSpeed(speed), style: style),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SpeedPresetChip extends StatelessWidget {
  const _SpeedPresetChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: selected
            ? accent.withValues(alpha: 0.14)
            : VellumPalette.surfaceElevated,
        foregroundColor: selected ? accent : VellumPalette.textPrimary,
        side: BorderSide(
          color: selected ? accent : VellumPalette.hairline,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(vellumCornerRadius),
        ),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.fade,
        style: vellumTabularStyle.copyWith(
          fontSize: 13,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }
}
