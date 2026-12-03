import 'package:material_ui/material_ui.dart';

class VellumPalette {
  static const Color bg = Color(0xFF14110F);
  static const Color surface = Color(0xFF1E1916);
  static const Color surfaceElevated = Color(0xFF28211C);
  static const Color hairline = Color(0xFF362D27);
  static const Color textPrimary = Color(0xFFEFE8DC);
  static const Color textSecondary = Color(0xFFA89C8E);
  static const Color textMuted = Color(0xFF756A5E);

  static const Map<String, Color> accents = {
    'amber': Color(0xFFD49B54),
    'clay': Color(0xFFC97355),
    'sage': Color(0xFF8EA887),
    'teal': Color(0xFF7AA3A1),
    'slate': Color(0xFF839AB0),
    'plum': Color(0xFFB5889B),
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

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: VellumPalette.bg,
    cardColor: VellumPalette.surface,
    dividerColor: VellumPalette.hairline,
    appBarTheme: const AppBarTheme(
      backgroundColor: VellumPalette.bg,
      foregroundColor: VellumPalette.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: VellumPalette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: VellumPalette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: VellumPalette.hairline),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      inactiveTrackColor: VellumPalette.hairline,
      thumbColor: accent,
      overlayColor: accent.withValues(alpha: 0.16),
      trackHeight: 3.5,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: VellumPalette.surfaceElevated,
      contentTextStyle: const TextStyle(color: VellumPalette.textPrimary),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: VellumPalette.hairline),
      ),
      behavior: SnackBarBehavior.floating,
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
  fontFeatures: [FontFeature.tabularFigures()],
);
