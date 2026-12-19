import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/time_format.dart';
import '../../features/player/sleep_timer.dart';
import '../../features/player/vellum_audio_handler.dart';
import '../../state/vellum_providers.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';
import 'vellum_numeric_field.dart';

Future<void> showSleepTimerSheet(
  BuildContext context, {
  required bool hasChapter,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _SleepTimerSheet(hasChapter: hasChapter),
  );
}

class _SleepTimerSheet extends ConsumerStatefulWidget {
  const _SleepTimerSheet({required this.hasChapter});

  final bool hasChapter;

  @override
  ConsumerState<_SleepTimerSheet> createState() => _SleepTimerSheetState();
}

class _SleepTimerSheetState extends ConsumerState<_SleepTimerSheet> {
  static const _row1 = <(String, int?)>[
    ('5 min', 5),
    ('15 min', 15),
    ('30 min', 30),
    ('45 min', 45),
  ];

  static const _row2 = <(String, int?)>[
    ('1 hr', 60),
    ('2 hr', 120),
    ('6 hr', 360),
    ('Custom', null),
  ];

  late final bool _showStatusCardOnOpen;
  SleepTimerState? _lastActiveTimer;

  @override
  void initState() {
    super.initState();
    // Decide status-card visibility once on open so selecting a preset or
    // tapping Off does not pop/collapse the layout mid-dismiss animation.
    _showStatusCardOnOpen =
        ref.read(sleepTimerProvider).value?.isActive ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final timer =
        ref.watch(sleepTimerProvider).value ?? const SleepTimerState.off();
    if (timer.isActive) {
      _lastActiveTimer = timer;
    }
    final cardTimer = timer.isActive ? timer : _lastActiveTimer;
    final handler = ref.read(audioHandlerProvider);
    final accent = Theme.of(context).colorScheme.primary;

    return SafeArea(
      top: false,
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
                Icon(Icons.bedtime_rounded, color: accent, size: 22),
                const SizedBox(width: 8),
                Text(
                  'Sleep Timer',
                  style: vellumDisplayStyle.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            if (_showStatusCardOnOpen && cardTimer != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(vellumCornerRadius),
                  border: Border.all(color: accent.withValues(alpha: 0.38)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cardTimer.mode == SleepTimerMode.endOfChapter
                                ? 'End of chapter'
                                : formatDuration(
                                    cardTimer.remaining.inMilliseconds,
                                  ),
                            style: vellumTabularStyle.copyWith(
                              color: VellumPalette.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cardTimer.mode == SleepTimerMode.endOfChapter
                                ? 'Pauses when the current chapter ends'
                                : 'Pauses when the timer runs out',
                            style: const TextStyle(
                              color: VellumPalette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (cardTimer.mode == SleepTimerMode.countdown)
                      TextButton(
                        onPressed: () =>
                            handler.extendSleepTimer(const Duration(minutes: 5)),
                        child: const Text('+5m'),
                      ),
                    TextButton(
                      onPressed: () {
                        handler.cancelSleepTimer();
                        Navigator.of(context).pop();
                      },
                      child: const Text('Off'),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            _buildPresetRow(context, _row1, timer, handler),
            const SizedBox(height: 8),
            _buildPresetRow(context, _row2, timer, handler),
            if (widget.hasChapter) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () {
                  handler.setSleepTimerEndOfChapter();
                  Navigator.of(context).pop();
                },
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  side: BorderSide(
                    color: timer.mode == SleepTimerMode.endOfChapter
                        ? accent
                        : VellumPalette.hairline,
                  ),
                  foregroundColor: timer.mode == SleepTimerMode.endOfChapter
                      ? accent
                      : VellumPalette.textPrimary,
                ),
                icon: const Icon(Icons.skip_next_rounded, size: 19),
                label: const Text('End of current chapter'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPresetRow(
    BuildContext context,
    List<(String, int?)> items,
    SleepTimerState timer,
    VellumAudioHandler handler,
  ) {
    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _TimerPresetChip(
              label: items[i].$1,
              onTap: () async {
                final mins = items[i].$2;
                if (mins != null) {
                  handler.setSleepTimer(Duration(minutes: mins));
                  Navigator.of(context).pop();
                  return;
                }
                final initial = timer.mode == SleepTimerMode.countdown &&
                        timer.remaining > Duration.zero
                    ? timer.remaining
                    : const Duration(minutes: 15);
                final picked = await showDialog<Duration>(
                  context: context,
                  builder: (_) => _CustomSleepTimerDialog(
                    initialDuration: initial,
                    isUpdating: timer.mode == SleepTimerMode.countdown,
                  ),
                );
                if (picked != null && picked > Duration.zero) {
                  handler.setSleepTimer(picked);
                  if (context.mounted) Navigator.of(context).pop();
                }
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _TimerPresetChip extends StatelessWidget {
  const _TimerPresetChip({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: VellumPalette.surfaceElevated,
        foregroundColor: VellumPalette.textPrimary,
        side: const BorderSide(color: VellumPalette.hairline),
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
        style: const TextStyle(fontSize: 13),
      ),
    );
  }
}

class _CustomSleepTimerDialog extends StatefulWidget {
  const _CustomSleepTimerDialog({
    required this.initialDuration,
    required this.isUpdating,
  });

  final Duration initialDuration;
  final bool isUpdating;

  @override
  State<_CustomSleepTimerDialog> createState() =>
      _CustomSleepTimerDialogState();
}

class _CustomSleepTimerDialogState extends State<_CustomSleepTimerDialog> {
  late final TextEditingController _hoursController;
  late final TextEditingController _minutesController;
  late final FocusNode _hoursFocus;
  late final FocusNode _minutesFocus;

  @override
  void initState() {
    super.initState();
    final totalMinutes =
        (widget.initialDuration.inSeconds / 60).ceil().clamp(1, 5999);
    _hoursController =
        TextEditingController(text: (totalMinutes ~/ 60).toString());
    _minutesController =
        TextEditingController(text: (totalMinutes % 60).toString());
    _hoursFocus = FocusNode()
      ..addListener(() => _selectAllOnFocus(_hoursFocus, _hoursController));
    _minutesFocus = FocusNode()
      ..addListener(() => _selectAllOnFocus(_minutesFocus, _minutesController));
  }

  @override
  void dispose() {
    _hoursFocus.dispose();
    _minutesFocus.dispose();
    _hoursController.dispose();
    _minutesController.dispose();
    super.dispose();
  }

  void _selectAllOnFocus(FocusNode focus, TextEditingController controller) {
    if (focus.hasFocus && controller.text.isNotEmpty) {
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
    }
  }

  Duration get _enteredDuration {
    final hours = int.tryParse(_hoursController.text.trim()) ?? 0;
    final minutes = int.tryParse(_minutesController.text.trim()) ?? 0;
    return Duration(hours: hours, minutes: minutes);
  }

  void _submit() {
    final d = _enteredDuration;
    if (d <= Duration.zero) return;
    Navigator.of(context).pop(d);
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final canStart = _enteredDuration > Duration.zero;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.bedtime_rounded, color: accent, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Custom Timer',
                    style: vellumDisplayStyle.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: VellumNumericField(
                      label: 'Hours',
                      icon: Icons.hourglass_bottom_rounded,
                      suffixText: 'hr',
                      controller: _hoursController,
                      focusNode: _hoursFocus,
                      maxDigits: 2,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: () => _minutesFocus.requestFocus(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: VellumNumericField(
                      label: 'Minutes',
                      icon: Icons.schedule_rounded,
                      suffixText: 'min',
                      controller: _minutesController,
                      focusNode: _minutesFocus,
                      maxDigits: 3,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: _submit,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: canStart ? _submit : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(widget.isUpdating ? 'Update timer' : 'Start timer'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
