import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/vellum_theme.dart';

/// Compact numeric input field with icon label and unit suffix, shared across
/// settings and sleep timer sheets.
class VellumNumericField extends StatelessWidget {
  const VellumNumericField({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    required this.suffixText,
    required this.controller,
    required this.focusNode,
    this.maxDigits = 3,
    this.textInputAction = TextInputAction.done,
    this.onChanged,
    this.onSubmitted,
  }) : assert(icon != null || leading != null);

  final String label;
  final IconData? icon;
  final Widget? leading;
  final String suffixText;
  final TextEditingController controller;
  final FocusNode focusNode;
  final int maxDigits;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            leading ?? Icon(icon, size: 15, color: VellumPalette.textSecondary),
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
          textInputAction: textInputAction,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(maxDigits),
          ],
          style: vellumTabularStyle.copyWith(
            color: VellumPalette.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          onChanged: onChanged,
          onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          decoration: InputDecoration(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            suffixText: suffixText,
            suffixStyle: const TextStyle(
              color: VellumPalette.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
