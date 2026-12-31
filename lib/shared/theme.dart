// Colours, corners and the look of every control: the same for the web and Android.
import 'package:flutter/material.dart';

// Tailwind-style tokens: slate grays, indigo accent, white cards with hairline borders, rounded-lg corners.
class Tw {
  static const slate50 = Color(0xFFF8FAFC), slate100 = Color(0xFFF1F5F9), slate200 = Color(0xFFE2E8F0);
  static const slate300 = Color(0xFFCBD5E1), slate400 = Color(0xFF94A3B8), slate500 = Color(0xFF64748B);
  static const slate700 = Color(0xFF334155), slate800 = Color(0xFF1E293B), slate900 = Color(0xFF0F172A);
  static const slate950 = Color(0xFF020617);
  static const indigo100 = Color(0xFFE0E7FF), indigo400 = Color(0xFF818CF8), indigo600 = Color(0xFF4F46E5);
  static const indigo900 = Color(0xFF312E81);
  static const emerald100 = Color(0xFFD1FAE5), emerald600 = Color(0xFF059669), emerald800 = Color(0xFF065F46);
  static const red100 = Color(0xFFFEE2E2), red600 = Color(0xFFDC2626), red800 = Color(0xFF991B1B);
}

ThemeData appTheme(Brightness b) {
  const seed = Color(0xFF4F46E5); // indigo
  final light = b == Brightness.light;
  final cs = ColorScheme.fromSeed(seedColor: seed, brightness: b).copyWith(
    primary: light ? Tw.indigo600 : Tw.indigo400,
    onPrimary: light ? Colors.white : Tw.slate950,
    primaryContainer: light ? Tw.indigo100 : Tw.indigo900,
    onPrimaryContainer: light ? Tw.indigo900 : Tw.indigo100,
    secondaryContainer: light ? Tw.slate100 : Tw.slate800,
    onSecondaryContainer: light ? Tw.slate900 : Tw.slate100,
    tertiary: Tw.emerald600,
    tertiaryContainer: light ? Tw.emerald100 : Tw.emerald800,
    onTertiaryContainer: light ? Tw.emerald800 : Tw.emerald100,
    error: Tw.red600,
    errorContainer: light ? Tw.red100 : Tw.red800,
    onErrorContainer: light ? Tw.red800 : Tw.red100,
    surface: light ? Colors.white : Tw.slate900,
    onSurface: light ? Tw.slate900 : Tw.slate100,
    onSurfaceVariant: light ? Tw.slate500 : Tw.slate400,
    surfaceContainerLowest: light ? Tw.slate50 : Tw.slate950,
    surfaceContainerLow: light ? Colors.white : Tw.slate900,
    surfaceContainer: light ? Colors.white : Tw.slate900,
    surfaceContainerHigh: light ? Tw.slate100 : Tw.slate800,
    surfaceContainerHighest: light ? Tw.slate200 : Tw.slate700,
    outline: light ? Tw.slate300 : Tw.slate700,
    outlineVariant: light ? Tw.slate200 : Tw.slate800,
  );
  const r8 = BorderRadius.all(Radius.circular(8)), r12 = BorderRadius.all(Radius.circular(12));
  final base = ThemeData(colorScheme: cs);
  OutlineInputBorder field(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: r8,
    borderSide: BorderSide(color: c, width: w),
  );
  return base.copyWith(
    scaffoldBackgroundColor: cs.surfaceContainerLowest,
    dividerColor: cs.outlineVariant,
    appBarTheme: AppBarTheme(
      backgroundColor: cs.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: cs.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: r12,
        side: BorderSide(color: cs.outlineVariant),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: r8,
        side: BorderSide(color: cs.outline),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: const RoundedRectangleBorder(borderRadius: r8)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: const RoundedRectangleBorder(borderRadius: r8),
        side: BorderSide(color: cs.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: const RoundedRectangleBorder(borderRadius: r8)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: cs.primary,
      foregroundColor: cs.onPrimary,
      shape: const RoundedRectangleBorder(borderRadius: r12),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surface,
      shape: const RoundedRectangleBorder(borderRadius: r12),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: cs.surface, surfaceTintColor: Colors.transparent),
    listTileTheme: const ListTileThemeData(shape: RoundedRectangleBorder(borderRadius: r8)),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: cs.surface,
      indicatorColor: cs.primaryContainer,
      indicatorShape: const RoundedRectangleBorder(borderRadius: r8),
      labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cs.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: field(cs.outline),
      enabledBorder: field(cs.outline),
      focusedBorder: field(cs.primary, 2),
      hintStyle: TextStyle(color: cs.onSurfaceVariant),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: r8)),
        side: WidgetStatePropertyAll(BorderSide(color: cs.outline)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.primaryContainer : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.onPrimaryContainer : cs.onSurface,
        ),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: r8),
    ),
  );
}
