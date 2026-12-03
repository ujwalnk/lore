import 'package:flutter/material.dart';

Color _hsl(double h, double s, double l) =>
    HSLColor.fromAHSL(1, h, s, l).toColor();

/// Port of lib/theme.ts (shadcn tokens).
class AppColors {
  static final primary = _hsl(22, .85, .39);
  static const lightBg = Colors.white;
  static final lightFg = _hsl(0, 0, .039);
  static final lightMuted = _hsl(0, 0, .961);
  static final lightMutedFg = _hsl(0, 0, .451);
  static final lightBorder = _hsl(0, 0, .898);
  static final darkBg = _hsl(0, 0, .039);
  static final darkFg = _hsl(0, 0, .98);
  static final darkMuted = _hsl(0, 0, .149);
  static final darkMutedFg = _hsl(0, 0, .639);
  static final darkBorder = _hsl(0, 0, .149);
  static final destructive = _hsl(0, .842, .602);
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = dark ? AppColors.darkBg : AppColors.lightBg;
  final fg = dark ? AppColors.darkFg : AppColors.lightFg;
  final scheme = ColorScheme(
    brightness: b,
    primary: AppColors.primary,
    onPrimary: Colors.white,
    secondary: dark ? AppColors.darkMuted : AppColors.lightMuted,
    onSecondary: fg,
    error: AppColors.destructive,
    onError: Colors.white,
    surface: bg,
    onSurface: fg,
    surfaceContainerHighest: dark ? AppColors.darkMuted : AppColors.lightMuted,
    outline: dark ? AppColors.darkBorder : AppColors.lightBorder,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  return base.copyWith(
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerColor: scheme.outline,
    textTheme: base.textTheme.apply(bodyColor: fg, displayColor: fg).copyWith(
          headlineSmall: const TextStyle(fontFamily: 'YoungSerif', fontSize: 24),
          titleLarge: const TextStyle(fontFamily: 'YoungSerif', fontSize: 20),
        ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      isDense: true,
    ),
    sliderTheme: SliderThemeData(activeTrackColor: AppColors.primary),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: bg),
  );
}

Color parseHex(String hex, {Color fallback = Colors.black}) {
  var h = hex.replaceAll('#', '').trim();
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  if (h.length == 6) h = 'FF$h';
  final v = int.tryParse(h, radix: 16);
  return v == null ? fallback : Color(v);
}

String toHex(Color c) =>
    '#${(c.value & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
