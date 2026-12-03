import 'package:flutter/material.dart';

class ColorTheme {
  final String name;
  final String foreground, background;
  final bool isDark;
  const ColorTheme(this.name, this.foreground, this.background, this.isDark);
  Map<String, dynamic> toJson() => {
        'name': name,
        'foreground': foreground,
        'background': background,
        'isDark': isDark,
      };
  factory ColorTheme.fromJson(Map<String, dynamic> j) => ColorTheme(
      j['name'], j['foreground'], j['background'], j['isDark'] == true);
}

class Preferences {
  final String darkMode; // app appearance: auto (system) | on | off
  final bool dynamicColor; // Material You colours for the app chrome
  final List<ColorTheme> colorThemes;
  final String lightTheme, darkTheme;
  final double scale, lineHeight, marginH, marginV;
  final String alignment, fontFamily; // left|justify
  final String columns; // auto|1|2
  final bool scroll, animation, showReaderUi;
  final String readaloudColor, readaloudStyle; // yellow.. / highlight|underline
  final bool rewindEnabled;
  final int rewindAfterInterruption, rewindAfterBreak;
  final List<Map<String, String>> customFonts; // {name, filename}
  final double audioSpeed, readaloudSpeed;

  const Preferences({
    this.darkMode = 'auto',
    this.dynamicColor = true,
    this.colorThemes = defaultThemes,
    this.lightTheme = 'Day',
    this.darkTheme = 'Night',
    this.scale = 1.0,
    this.lineHeight = 1.4,
    this.marginH = 1.0,
    this.marginV = 1.0,
    this.alignment = 'justify',
    this.fontFamily = 'Literata',
    this.columns = 'auto',
    this.scroll = false,
    this.animation = true,
    this.showReaderUi = false,
    this.readaloudColor = 'yellow',
    this.readaloudStyle = 'highlight',
    this.rewindEnabled = true,
    this.rewindAfterInterruption = 3,
    this.rewindAfterBreak = 10,
    this.customFonts = const [],
    this.audioSpeed = 1.0,
    this.readaloudSpeed = 1.0,
  });

  static const defaultThemes = [
    ColorTheme('Day', '#212529', '#FFFFFF', false),
    ColorTheme('Sepia', '#6d4b40', '#fff9db', false),
    ColorTheme('Crisp White', '#000000', '#FFFFFF', false),
    ColorTheme('Night', '#dee2e6', '#212529', true),
  ];

  ColorTheme themeNamed(String n) =>
      colorThemes.firstWhere((t) => t.name == n, orElse: () => defaultThemes[0]);

  ColorTheme activeTheme(Brightness system) {
    final dark = darkMode == 'auto' ? system == Brightness.dark : darkMode == 'on';
    return themeNamed(dark ? darkTheme : lightTheme);
  }

  Brightness? get brightnessOverride => switch (darkMode) {
        'on' => Brightness.dark,
        'off' => Brightness.light,
        _ => null,
      };

  Preferences copyWith({
    String? darkMode, bool? dynamicColor, List<ColorTheme>? colorThemes, String? lightTheme,
    String? darkTheme, double? scale, double? lineHeight, double? marginH,
    double? marginV, String? alignment, String? fontFamily, String? columns,
    bool? scroll, bool? animation, bool? showReaderUi, String? readaloudColor,
    String? readaloudStyle, bool? rewindEnabled, int? rewindAfterInterruption,
    int? rewindAfterBreak, List<Map<String, String>>? customFonts,
    double? audioSpeed, double? readaloudSpeed,
  }) =>
      Preferences(
        darkMode: darkMode ?? this.darkMode,
        dynamicColor: dynamicColor ?? this.dynamicColor,
        colorThemes: colorThemes ?? this.colorThemes,
        lightTheme: lightTheme ?? this.lightTheme,
        darkTheme: darkTheme ?? this.darkTheme,
        scale: scale ?? this.scale,
        lineHeight: lineHeight ?? this.lineHeight,
        marginH: marginH ?? this.marginH,
        marginV: marginV ?? this.marginV,
        alignment: alignment ?? this.alignment,
        fontFamily: fontFamily ?? this.fontFamily,
        columns: columns ?? this.columns,
        scroll: scroll ?? this.scroll,
        animation: animation ?? this.animation,
        showReaderUi: showReaderUi ?? this.showReaderUi,
        readaloudColor: readaloudColor ?? this.readaloudColor,
        readaloudStyle: readaloudStyle ?? this.readaloudStyle,
        rewindEnabled: rewindEnabled ?? this.rewindEnabled,
        rewindAfterInterruption:
            rewindAfterInterruption ?? this.rewindAfterInterruption,
        rewindAfterBreak: rewindAfterBreak ?? this.rewindAfterBreak,
        customFonts: customFonts ?? this.customFonts,
        audioSpeed: audioSpeed ?? this.audioSpeed,
        readaloudSpeed: readaloudSpeed ?? this.readaloudSpeed,
      );

  Map<String, dynamic> toJson() => {
        'darkMode': darkMode,
        'dynamicColor': dynamicColor,
        'colorThemes': colorThemes.map((e) => e.toJson()).toList(),
        'lightTheme': lightTheme,
        'darkTheme': darkTheme,
        'scale': scale,
        'lineHeight': lineHeight,
        'marginH': marginH,
        'marginV': marginV,
        'alignment': alignment,
        'fontFamily': fontFamily,
        'columns': columns,
        'scroll': scroll,
        'animation': animation,
        'showReaderUi': showReaderUi,
        'readaloudColor': readaloudColor,
        'readaloudStyle': readaloudStyle,
        'rewindEnabled': rewindEnabled,
        'rewindAfterInterruption': rewindAfterInterruption,
        'rewindAfterBreak': rewindAfterBreak,
        'customFonts': customFonts,
        'audioSpeed': audioSpeed,
        'readaloudSpeed': readaloudSpeed,
      };

  factory Preferences.fromJson(Map<String, dynamic> j) {
    const d = Preferences();
    return Preferences(
      darkMode: j['darkMode'] ?? d.darkMode,
      dynamicColor: j['dynamicColor'] ?? d.dynamicColor,
      colorThemes: (j['colorThemes'] as List?)
              ?.map((e) => ColorTheme.fromJson((e as Map).cast()))
              .toList() ??
          d.colorThemes,
      lightTheme: j['lightTheme'] ?? d.lightTheme,
      darkTheme: j['darkTheme'] ?? d.darkTheme,
      scale: (j['scale'] ?? d.scale).toDouble(),
      lineHeight: (j['lineHeight'] ?? d.lineHeight).toDouble(),
      marginH: (j['marginH'] ?? d.marginH).toDouble(),
      marginV: (j['marginV'] ?? d.marginV).toDouble(),
      alignment: j['alignment'] ?? d.alignment,
      fontFamily: j['fontFamily'] ?? d.fontFamily,
      columns: j['columns'] ?? d.columns,
      scroll: j['scroll'] ?? d.scroll,
      animation: j['animation'] ?? d.animation,
      showReaderUi: j['showReaderUi'] ?? d.showReaderUi,
      readaloudColor: j['readaloudColor'] ?? d.readaloudColor,
      readaloudStyle: j['readaloudStyle'] ?? d.readaloudStyle,
      rewindEnabled: j['rewindEnabled'] ?? d.rewindEnabled,
      rewindAfterInterruption:
          j['rewindAfterInterruption'] ?? d.rewindAfterInterruption,
      rewindAfterBreak: j['rewindAfterBreak'] ?? d.rewindAfterBreak,
      customFonts: ((j['customFonts'] as List?) ?? const [])
          .map((e) => (e as Map).cast<String, String>())
          .toList(),
      audioSpeed: (j['audioSpeed'] ?? d.audioSpeed).toDouble(),
      readaloudSpeed: (j['readaloudSpeed'] ?? d.readaloudSpeed).toDouble(),
    );
  }
}

const highlightColors = {
  'yellow': Color(0xFFFFFF00),
  'red': Color(0xFFFF0000),
  'green': Color(0xFF00FF00),
  'blue': Color(0xFF0000FF),
  'magenta': Color(0xFFFF00FF),
};
