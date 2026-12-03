#!/usr/bin/env python3
"""Generates lib/models/prefs.dart from one field list (so ctor/copyWith/json never drift)."""
import sys

# (name, dart type, default expression)
FIELDS = [
    # ---- app / theme
    ("darkMode", "String", "'auto'"),
    ("dynamicColor", "bool", "false"),   # used by lib/main.dart; CHECK default vs your git history
    ("colorThemes", "List<ColorTheme>", "defaultThemes"),
    ("lightTheme", "String", "'Day'"),
    ("darkTheme", "String", "'Night'"),
    # ---- fonts
    ("defaultFont", "String", "'serif'"),            # serif | sans-serif
    ("serifFont", "String", "'Bookerly'"),
    ("sansFont", "String", "'Roboto'"),
    ("monoFont", "String", "'Courier New'"),
    ("overrideFont", "bool", "true"),
    ("ignorePublisherFonts", "List<String>", "const []"),  # subset of serif|sans-serif|monospace
    ("scale", "double", "1.0"),
    ("minFontSize", "double", "8"),
    ("fontWeight", "int", "400"),
    ("customFonts", "List<Map<String, String>>", "const []"),
    # ---- paragraph layout
    ("overrideLayout", "bool", "false"),
    ("useBookLayout", "bool", "false"),
    ("paragraphMargin", "double", "0.6"),
    ("lineHeight", "double", "1.4"),
    ("wordSpacing", "double", "0"),
    ("letterSpacing", "double", "0"),
    ("textIndent", "double", "0"),
    ("alignment", "String", "'justify'"),            # left | justify
    ("hyphenation", "bool", "true"),
    # ---- page layout
    ("marginTop", "double", "22"),
    ("marginBottom", "double", "22"),
    ("marginLeft", "double", "22"),
    ("marginRight", "double", "22"),
    ("gapPercent", "double", "0"),
    ("columns", "String", "'auto'"),                 # auto | 1 | 2
    ("maxColumns", "int", "2"),
    ("maxInlineSize", "double", "720"),
    ("maxBlockSize", "double", "1440"),
    ("scroll", "bool", "false"),
    # ---- colors / images
    ("overrideColor", "bool", "true"),
    ("invertImagesInDark", "bool", "false"),
    ("transparentImageBg", "bool", "false"),
    ("bgImage", "String", "''"),
    ("bgOpacity", "double", "0.6"),
    ("bgSize", "String", "'cover'"),                 # cover | contain | repeat
    ("highlightOpacity", "double", "0.4"),
    # ---- dialogue highlighting
    ("dialogueHighlight", "bool", "false"),
    ("dialogueColor", "String", "''"),
    ("dialogueTextColor", "String", "''"),
    ("dialogueWeight", "String", "'normal'"),        # normal | slightly-heavier | bold
    ("dialogueItalic", "bool", "false"),
    # ---- read-aloud highlight
    ("readaloudColor", "String", "'yellow'"),
    ("readaloudCustomColor", "String", "''"),
    ("readaloudStyle", "String", "'highlight'"),     # highlight|underline|strikethrough|squiggly|outline
    # ---- reading ruler
    ("rulerEnabled", "bool", "false"),
    ("rulerStyle", "String", "'band'"),              # band | line
    ("rulerLines", "int", "2"),
    ("rulerPosition", "double", "33"),
    ("rulerOpacity", "double", "0.5"),
    ("rulerColor", "String", "'transparent'"),       # transparent|yellow|green|blue|rose
    ("rulerLineColor", "String", "'#808080'"),
    ("rulerThickness", "double", "2"),
    # ---- header / footer
    ("showHeader", "bool", "false"),
    ("showFooter", "bool", "false"),
    ("hfFontSize", "double", "11"),
    ("hfColor", "String", "''"),
    ("progressStyle", "String", "'percentage'"),     # percentage | fraction
    ("showRemainingPages", "bool", "false"),
    # ---- custom css
    ("customCss", "String", "''"),
    # ---- misc existing
    ("animation", "bool", "true"),
    ("showReaderUi", "bool", "false"),
    # ---- playback (not styling, kept as-is)
    ("rewindEnabled", "bool", "true"),
    ("rewindAfterInterruption", "int", "3"),
    ("rewindAfterBreak", "int", "10"),
    ("audioSpeed", "double", "1.0"),
    ("readaloudSpeed", "double", "1.0"),
]

# Keys that only exist to restyle the reader (used by "Reset reading style").
STYLE_KEYS = [n for n, _, _ in FIELDS if n not in (
    "darkMode", "dynamicColor", "colorThemes", "lightTheme", "darkTheme", "customFonts",
    "animation", "showReaderUi", "rewindEnabled", "rewindAfterInterruption",
    "rewindAfterBreak", "audioSpeed", "readaloudSpeed")]

# Hand-written fromJson expressions where an old saved format must be migrated.
CUSTOM_FROM = {
    "colorThemes": """_mergeThemes((j['colorThemes'] as List?)
              ?.map((e) => ColorTheme.fromJson((e as Map).cast()))
              .toList())""",
    "serifFont": "j['serifFont'] ?? (legacyFont != null && legacyFont != 'Original' ? legacyFont : d.serifFont)",
    "overrideFont": "j['overrideFont'] ?? (legacyFont == 'Original' ? false : d.overrideFont)",
    "marginTop": "((j['marginTop'] ?? (legacyV != null ? legacyV * 22 : d.marginTop)) as num).toDouble()",
    "marginBottom": "((j['marginBottom'] ?? (legacyV != null ? legacyV * 22 : d.marginBottom)) as num).toDouble()",
    "marginLeft": "((j['marginLeft'] ?? (legacyH != null ? legacyH * 22 : d.marginLeft)) as num).toDouble()",
    "marginRight": "((j['marginRight'] ?? (legacyH != null ? legacyH * 22 : d.marginRight)) as num).toDouble()",
    "customFonts": """((j['customFonts'] as List?) ?? const [])
          .map((e) => (e as Map).cast<String, String>())
          .toList()""",
}

def from_expr(name, typ):
    if name in CUSTOM_FROM:
        e = CUSTOM_FROM[name]
        return e
    if typ in ("String", "bool"):
        return f"j['{name}'] ?? d.{name}"
    if typ == "int":
        return f"((j['{name}'] ?? d.{name}) as num).toInt()"
    if typ == "double":
        return f"((j['{name}'] ?? d.{name}) as num).toDouble()"
    if typ == "List<String>":
        return f"(j['{name}'] as List?)?.map((e) => e.toString()).toList() ?? d.{name}"
    raise SystemExit(f"no from-json rule for {name}: {typ}")

def to_expr(name, typ):
    if name == "colorThemes":
        return "colorThemes.map((e) => e.toJson()).toList()"
    return name

out = []
w = out.append
w("""import 'package:flutter/material.dart';

class ColorTheme {
  final String name;
  final String foreground, background;
  final bool isDark;

  /// Link color; empty means "use the app default".
  final String link;
  const ColorTheme(this.name, this.foreground, this.background, this.isDark,
      [this.link = '']);
  Map<String, dynamic> toJson() => {
        'name': name,
        'foreground': foreground,
        'background': background,
        'isDark': isDark,
        'link': link,
      };
  factory ColorTheme.fromJson(Map<String, dynamic> j) => ColorTheme(
      j['name'], j['foreground'], j['background'], j['isDark'] == true,
      (j['link'] ?? '') as String);
}

/// Reader styling + app preferences. Generated by tool/gen_prefs.py - edit
/// the field list there rather than this file when adding options.
class Preferences {""")
for n, t, d in FIELDS:
    w(f"  final {t} {n};")
w("")
w("  const Preferences({")
for n, t, d in FIELDS:
    w(f"    this.{n} = {d},")
w("  });")
w("""
  static const defaultThemes = [
    ColorTheme('Day', '#212529', '#FFFFFF', false),
    ColorTheme('Sepia', '#6d4b40', '#fff9db', false),
    ColorTheme('Crisp White', '#000000', '#FFFFFF', false),
    ColorTheme('Night', '#dee2e6', '#212529', true),
    ColorTheme('Gray', '#222222', '#e0e0e0', false, '#4488cc'),
    ColorTheme('Gray Dark', '#c6c6c6', '#444444', true, '#88ccee'),
    ColorTheme('Sepia Dark', '#ffd595', '#342e25', true, '#48d1cc'),
    ColorTheme('Grass', '#232c16', '#d7dbbd', false, '#177b4d'),
    ColorTheme('Grass Dark', '#d8deba', '#333627', true, '#a6d608'),
    ColorTheme('Cherry', '#4e1609', '#f0d1d5', false, '#de3838'),
    ColorTheme('Cherry Dark', '#e5c4c8', '#462f32', true, '#ff646e'),
    ColorTheme('Sky', '#262d48', '#cedef5', false, '#2d53e5'),
    ColorTheme('Sky Dark', '#babee1', '#282e47', true, '#ff646e'),
    ColorTheme('Solarized', '#586e75', '#fdf6e3', false, '#268bd2'),
    ColorTheme('Solarized Dark', '#93a1a1', '#002b36', true, '#268bd2'),
    ColorTheme('Gruvbox', '#3c3836', '#fbf1c7', false, '#076678'),
    ColorTheme('Gruvbox Dark', '#ebdbb2', '#282828', true, '#83a598'),
    ColorTheme('Nord', '#2e3440', '#eceff4', false, '#5e81ac'),
    ColorTheme('Nord Dark', '#d8dee9', '#2e3440', true, '#88c0d0'),
    ColorTheme('Contrast', '#000000', '#ffffff', false, '#4488cc'),
    ColorTheme('Contrast Dark', '#ffffff', '#000000', true, '#88ccee'),
    ColorTheme('Sunset', '#423126', '#fff7f0', false, '#fe6b64'),
    ColorTheme('Sunset Dark', '#f6e1d7', '#3c2b25', true, '#ff9c94'),
  ];

  /// Saved prefs hold the theme list as it was when saved; add any built-in
  /// themes introduced since, without touching the user's own or edited ones.
  static List<ColorTheme> _mergeThemes(List<ColorTheme>? saved) {
    if (saved == null) return defaultThemes;
    final have = saved.map((t) => t.name).toSet();
    return [...saved, ...defaultThemes.where((t) => !have.contains(t.name))];
  }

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

  /// The prefs with every reader-styling option put back to its default,
  /// keeping themes, custom fonts, dark-mode choice and playback settings.
  Preferences resetReaderStyle() {
    const d = Preferences();
    return copyWith(""")
for k in STYLE_KEYS:
    w(f"      {k}: d.{k},")
w("""    );
  }

  Preferences copyWith({""")
for n, t, d in FIELDS:
    w(f"    {t}? {n},")
w("  }) =>\n      Preferences(")
for n, t, d in FIELDS:
    w(f"        {n}: {n} ?? this.{n},")
w("      );\n")
w("  Map<String, dynamic> toJson() => {")
for n, t, d in FIELDS:
    w(f"        '{n}': {to_expr(n, t)},")
w("      };\n")
w("""  factory Preferences.fromJson(Map<String, dynamic> j) {
    const d = Preferences();
    // Older versions stored one font name, and margins as multipliers of 22px.
    final legacyFont = j['fontFamily'] as String?;
    final legacyH = (j['marginH'] as num?)?.toDouble();
    final legacyV = (j['marginV'] as num?)?.toDouble();
    return Preferences(""")
for n, t, d in FIELDS:
    w(f"      {n}: {from_expr(n, t)},")
w("""    );
  }
}

const highlightColors = {
  'yellow': Color(0xFFFFFF00),
  'red': Color(0xFFFF0000),
  'green': Color(0xFF00FF00),
  'blue': Color(0xFF0000FF),
  'magenta': Color(0xFFFF00FF),
};
""")
from pathlib import Path
target = Path(__file__).resolve().parent.parent / "lib" / "models" / "prefs.dart"
target.write_text("\n".join(out) + "\n", encoding="utf-8")
print("wrote", target)
