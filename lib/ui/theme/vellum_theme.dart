import 'package:material_ui/material_ui.dart';

import 'library_card_border.dart';
import 'rustic.dart';

class VellumPalette {
  static const Color bg = Color(0xFF1A130E);
  static const Color surface = Color(0xFF241B15);
  static const Color surfaceElevated = Color(0xFF2D221A);
  static const Color hairline = Color(0xFF46362A);
  static const Color textPrimary = Color(0xFFEDE3D0);
  static const Color textSecondary = Color(0xFFB3A28C);
  static const Color textMuted = Color(0xFF857562);

  /// Aged brass, terracotta, moss, verdigris, slate ink and mulberry. The keys
  /// are saved in settings, so they keep their first names.
  static const Map<String, Color> accents = {
    'amber': Color(0xFFC8994F),
    'clay': Color(0xFFB86B4D),
    'sage': Color(0xFF8F9D6C),
    'teal': Color(0xFF71A08E),
    'slate': Color(0xFF8292A3),
    'plum': Color(0xFFA87788),
  };

  static String normalizeAccentKey(String key) {
    if (key == 'terracotta') return 'clay';
    return accents.containsKey(key) ? key : 'amber';
  }

  static Color accentFor(String key) {
    return accents[normalizeAccentKey(key)]!;
  }
}

ThemeData buildVellumTheme(String accentPreset) {
  final accent = VellumPalette.accentFor(accentPreset);

  final colorScheme = ColorScheme.dark(
    primary: accent,
    onPrimary: VellumPalette.bg,
    secondary: accent,
    onSecondary: VellumPalette.bg,
    surface: VellumPalette.surface,
    onSurface: VellumPalette.textPrimary,
    surfaceContainerHighest: VellumPalette.surfaceElevated,
    outline: VellumPalette.hairline,
  );

  const fieldBorder = LibraryCardBorder(
    borderSide: BorderSide(color: VellumPalette.textMuted),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: 'ZillaSlab',
    colorScheme: colorScheme,
    scaffoldBackgroundColor: VellumPalette.bg,
    cardColor: VellumPalette.surface,
    dividerColor: VellumPalette.hairline,
    appBarTheme: const AppBarTheme(
      backgroundColor: VellumPalette.bg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: VellumPalette.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: VellumPalette.surface,
      surfaceTintColor: Colors.transparent,
      shape: BookplateBorder(gilt: accent, radius: 8, isSheet: true),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: VellumPalette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: BookplateBorder(gilt: accent),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: VellumPalette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(vellumCornerRadius),
        side: const BorderSide(color: VellumPalette.hairline),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? BorderSide.none
              : BorderSide(color: brassRim(accent)),
        ),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      inactiveTrackColor: VellumPalette.hairline,
      thumbColor: accent,
      overlayColor: accent.withValues(alpha: 0.16),
      trackHeight: 5,
      trackShape: const GrooveSliderTrackShape(),
      thumbShape: const BrassKnobShape(),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: VellumPalette.surfaceElevated,
      contentTextStyle: const TextStyle(color: VellumPalette.textPrimary),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(vellumCornerRadius),
        side: const BorderSide(color: VellumPalette.hairline),
      ),
      behavior: SnackBarBehavior.floating,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
      labelStyle: const TextStyle(color: VellumPalette.textSecondary),
      hintStyle: const TextStyle(color: VellumPalette.textMuted, fontSize: 13),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(
        highlight: BorderSide(color: accent, width: 1.5),
      ),
    ),
  );
}

/// Book-title serif (Zilla Slab — compact, readable slab serif).
const TextStyle vellumSerifStyle = TextStyle(
  fontFamily: 'ZillaSlab',
  color: VellumPalette.textPrimary,
  letterSpacing: -0.2,
);

/// App branding & header serif (Josefin Slab — light geometric typewriter).
const TextStyle vellumDisplayStyle = TextStyle(
  fontFamily: 'JosefinSlab',
  color: VellumPalette.textPrimary,
  letterSpacing: 0.1,
);

const TextStyle vellumTabularStyle = TextStyle(
  fontFamily: 'ZillaSlab',
  fontFeatures: [FontFeature.tabularFigures()],
);

const TextStyle vellumDisplayTabularStyle = TextStyle(
  fontFamily: 'JosefinSlab',
  color: VellumPalette.textPrimary,
  fontFeatures: [FontFeature.tabularFigures()],
);

const WidgetStatePropertyAll<Color> vellumNoOverlay =
    WidgetStatePropertyAll<Color>(Colors.transparent);

/// Shared splash-free [InkWell] matching Vellum's subtle tap interaction style.
class VellumNoSplashInkWell extends StatelessWidget {
  const VellumNoSplashInkWell({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      splashFactory: NoSplash.splashFactory,
      overlayColor: vellumNoOverlay,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      borderRadius: borderRadius,
      onTap: onTap,
      onLongPress: onLongPress,
      child: child,
    );
  }
}

/// Shared drag handle pill for modal bottom sheets.
class VellumSheetHandle extends StatelessWidget {
  const VellumSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: VellumPalette.hairline,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}
