import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';

/// Brand seed. Used when the device has no Material You palette, or when the
/// user turns dynamic colour off. The app chrome NEVER changes with the
/// reader theme: reader colours (Day / Sepia / Night / custom) are applied
/// only inside the EPUB WebView and the reader's own bars.
const Color kSeedColor = Color(0xFFB45309);

/// Light + dark schemes for the whole app (Material 3).
///
/// [lightDynamic] / [darkDynamic] come from `DynamicColorBuilder`
/// (Android 12+ wallpaper colours); they are null elsewhere.
({ColorScheme light, ColorScheme dark}) buildSchemes({
  ColorScheme? lightDynamic,
  ColorScheme? darkDynamic,
  bool useDynamic = true,
}) {
  if (useDynamic && lightDynamic != null && darkDynamic != null) {
    return (
      light: lightDynamic.harmonized(),
      dark: darkDynamic.harmonized(),
    );
  }
  return (
    light: ColorScheme.fromSeed(seedColor: kSeedColor, brightness: Brightness.light),
    dark: ColorScheme.fromSeed(seedColor: kSeedColor, brightness: Brightness.dark),
  );
}

const _body = 'Inter'; // UI text
const _display = 'YoungSerif'; // headlines / book titles

ThemeData buildTheme(ColorScheme scheme) {
  final textTheme = const TextTheme(
    displayLarge: TextStyle(fontFamily: _display),
    displayMedium: TextStyle(fontFamily: _display),
    displaySmall: TextStyle(fontFamily: _display),
    headlineLarge: TextStyle(fontFamily: _display),
    headlineMedium: TextStyle(fontFamily: _display),
    headlineSmall: TextStyle(fontFamily: _display),
    titleLarge: TextStyle(fontFamily: _display),
    titleMedium: TextStyle(fontWeight: FontWeight.w600),
    labelLarge: TextStyle(fontWeight: FontWeight.w600),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: _body,
    textTheme: textTheme,
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      centerTitle: false,
      scrolledUnderElevation: 3, // M3 tonal elevation when content scrolls under
      surfaceTintColor: scheme.surfaceTint,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerHighest,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    ),
    searchBarTheme: SearchBarThemeData(
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      showDragHandle: true,
    ),
    dialogTheme: DialogThemeData(backgroundColor: scheme.surfaceContainerHigh),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    sliderTheme: const SliderThemeData(year2023: false),
    progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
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
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
