import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';

import '../core/theme.dart' show parseHex;
import '../models/prefs.dart';
import '../providers/providers.dart';
import 'reader_js.dart' show systemFontChoices;

/// Every font the pickers offer: bundled, imported, then common system fonts.
List<String> fontChoices(Preferences p) => {
      'EB Garamond',
      'Bookerly',
      'OpenDyslexic',
      ...p.customFonts.map((f) => f['name']!),
      ...systemFontChoices,
    }.toList();

final _hex6 = RegExp(r'^#?[0-9a-fA-F]{6}$');

/// Text field for a "#RRGGBB" colour; only valid values are reported.
class _HexField extends StatefulWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const _HexField({required this.value, required this.onChanged});
  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final TextEditingController _c = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(_HexField old) {
    super.didUpdateWidget(old);
    if (widget.value.isEmpty && old.value.isNotEmpty) _c.clear();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _c,
        decoration: const InputDecoration(hintText: 'Default  (#RRGGBB)'),
        autocorrect: false,
        maxLength: 7,
        buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
        onChanged: (v) {
          final t = v.trim();
          if (_hex6.hasMatch(t)) widget.onChanged(t.startsWith('#') ? t : '#$t');
        },
      );
}

/// Holds the value locally while dragging and applies it on release, so the
/// book is not restyled on every tick.
class _CommitSlider extends StatefulWidget {
  final double value, min, max;
  final int divisions;
  final String Function(double) fmt;
  final ValueChanged<double> onCommit;
  const _CommitSlider({super.key, required this.value, required this.min, required this.max, required this.divisions, required this.fmt, required this.onCommit});
  @override
  State<_CommitSlider> createState() => _CommitSliderState();
}

class _CommitSliderState extends State<_CommitSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final v = (_drag ?? widget.value).clamp(widget.min, widget.max).toDouble();
    return Row(children: [
      Expanded(
        child: Slider(
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          value: v,
          label: widget.fmt(v),
          onChanged: (x) => setState(() => _drag = x),
          onChangeEnd: (x) {
            widget.onCommit(x);
            setState(() => _drag = null);
          },
        ),
      ),
      SizedBox(width: 56, child: Text(widget.fmt(v), textAlign: TextAlign.end)),
    ]);
  }
}

class ReadingSettingsSheet extends ConsumerStatefulWidget {
  final bool hasReadaloud;
  const ReadingSettingsSheet({super.key, this.hasReadaloud = false});
  @override
  ConsumerState<ReadingSettingsSheet> createState() => _ReadingSettingsSheetState();
}

class _ReadingSettingsSheetState extends ConsumerState<ReadingSettingsSheet> {
  int _tab = 0;

  Future<void> _pickBackground() async {
    final r = await FilePicker.pickFiles(type: FileType.image);
    final src = (r.isEmpty) ? null : r.first.path;
    if (src == null) return;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(pth.join(base.path, 'backgrounds'));
    await dir.create(recursive: true);
    final dest = pth.join(dir.path, pth.basename(src));
    await File(src).copy(dest);
    ref.read(prefsProvider.notifier).update((x) => x.copyWith(bgImage: dest));
  }

  Future<void> _editCss(String current) async {
    final c = TextEditingController(text: current);
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Custom CSS'),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: c,
            minLines: 6,
            maxLines: 12,
            autocorrect: false,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: const InputDecoration(hintText: 'p { text-indent: 1.5em; }'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              ref.read(prefsProvider.notifier).update((x) => x.copyWith(customCss: c.text));
              Navigator.pop(d);
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    c.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(prefsProvider);
    final set = ref.read(prefsProvider.notifier).update;

    Widget row(String label, Widget child) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [SizedBox(width: 110, child: Text(label)), Expanded(child: child)]),
        );

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 2),
          child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
        );

    Widget sw(String title, bool value, ValueChanged<bool> onChanged, {String? subtitle}) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle, style: const TextStyle(fontSize: 12)),
          value: value,
          onChanged: onChanged,
        );

    Widget slider(String label, double value, double min, double max, int divisions, String Function(double) fmt, ValueChanged<double> onChanged) =>
        row(label, _CommitSlider(key: ValueKey(label), value: value, min: min, max: max, divisions: divisions, fmt: fmt, onCommit: onChanged));

    Widget seg(String label, String value, Map<String, String> options, ValueChanged<String> onChanged) => row(
          label,
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [for (final e in options.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {value},
            onSelectionChanged: (s) => onChanged(s.first),
          ),
        );

    Widget fontDrop(String label, String value, ValueChanged<String> onChanged) {
      final items = fontChoices(p);
      return row(
        label,
        DropdownButton<String>(
          isExpanded: true,
          value: items.contains(value) ? value : null,
          hint: Text(value),
          items: [for (final f in items) DropdownMenuItem(value: f, child: Text(f))],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      );
    }

    Widget colorField(String label, String value, ValueChanged<String> onChanged) => row(
          label,
          Row(children: [
            Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: value.isEmpty ? null : parseHex(value, fallback: Colors.transparent),
                border: Border.all(color: Colors.grey),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Expanded(child: _HexField(value: value, onChanged: onChanged)),
            if (value.isNotEmpty)
              IconButton(icon: const Icon(Icons.close_rounded, size: 18), tooltip: 'Use default', onPressed: () => onChanged('')),
          ]),
        );

    String pct(double v) => '${(v * 100).round()}%';
    String px(double v) => '${v.round()} px';
    String em(double v) => '${v.toStringAsFixed(1)} em';

    // ------------------------------------------------------------------ font
    final fontTab = <Widget>[
      sw('Override book font', p.overrideFont, (v) => set((x) => x.copyWith(overrideFont: v)),
          subtitle: 'Replace the fonts and body text sizes the book sets'),
      seg('Default font', p.defaultFont, const {'serif': 'Serif', 'sans-serif': 'Sans-serif'}, (v) => set((x) => x.copyWith(defaultFont: v))),
      fontDrop('Serif font', p.serifFont, (v) => set((x) => x.copyWith(serifFont: v))),
      fontDrop('Sans-serif font', p.sansFont, (v) => set((x) => x.copyWith(sansFont: v))),
      fontDrop('Monospace font', p.monoFont, (v) => set((x) => x.copyWith(monoFont: v))),
      row(
        'Ignore book fonts',
        Wrap(spacing: 8, children: [
          for (final g in const ['serif', 'sans-serif', 'monospace'])
            FilterChip(
              label: Text(g),
              selected: p.ignorePublisherFonts.contains(g),
              onSelected: (on) => set((x) => x.copyWith(
                    ignorePublisherFonts: on ? [...x.ignorePublisherFonts, g] : x.ignorePublisherFonts.where((e) => e != g).toList(),
                  )),
            ),
        ]),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 110, bottom: 4),
        child: Text('A book that asks for a plain serif, sans-serif or monospace font gets yours instead.', style: TextStyle(fontSize: 12)),
      ),
      heading('Size and weight'),
      slider('Font size', p.scale, .6, 2.4, 18, pct, (v) => set((x) => x.copyWith(scale: v))),
      slider('Minimum size', p.minFontSize, 0, 40, 40, px, (v) => set((x) => x.copyWith(minFontSize: v.roundToDouble()))),
      slider('Font weight', p.fontWeight.toDouble(), 100, 900, 8, (v) => '${v.round()}', (v) => set((x) => x.copyWith(fontWeight: (v / 100).round() * 100))),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Custom fonts'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () {
          final router = GoRouter.of(context);
          Navigator.pop(context);
          router.push('/custom-fonts');
        },
      ),
    ];

    // ---------------------------------------------------------------- layout
    final layoutTab = <Widget>[
      sw('Override book layout', p.overrideLayout, (v) => set((x) => x.copyWith(overrideLayout: v)),
          subtitle: 'Make the paragraph settings below beat the book\u2019s own spacing and indents'),
      sw('Use book layout', p.useBookLayout, (v) => set((x) => x.copyWith(useBookLayout: v)),
          subtitle: 'Leave paragraph formatting entirely to the book'),
      if (!p.useBookLayout) ...[
        heading('Paragraph'),
        slider('Paragraph gap', p.paragraphMargin, 0, 4, 40, em, (v) => set((x) => x.copyWith(paragraphMargin: v))),
        slider('Line spacing', p.lineHeight, 1.0, 3.0, 20, (v) => v.toStringAsFixed(1), (v) => set((x) => x.copyWith(lineHeight: v))),
        slider('Word spacing', p.wordSpacing, -4, 8, 24, px, (v) => set((x) => x.copyWith(wordSpacing: v))),
        slider('Letter spacing', p.letterSpacing, -2, 4, 12, px, (v) => set((x) => x.copyWith(letterSpacing: v))),
        slider('Text indent', p.textIndent, -2, 4, 12, em, (v) => set((x) => x.copyWith(textIndent: v))),
        sw('Full justification', p.alignment == 'justify', (v) => set((x) => x.copyWith(alignment: v ? 'justify' : 'left'))),
        sw('Hyphenation', p.hyphenation, (v) => set((x) => x.copyWith(hyphenation: v))),
      ],
      heading('Page'),
      slider('Top margin', p.marginTop, 0, 144, 36, px, (v) => set((x) => x.copyWith(marginTop: v))),
      slider('Bottom margin', p.marginBottom, 0, 144, 36, px, (v) => set((x) => x.copyWith(marginBottom: v))),
      slider('Left margin', p.marginLeft, 0, 144, 36, px, (v) => set((x) => x.copyWith(marginLeft: v))),
      slider('Right margin', p.marginRight, 0, 144, 36, px, (v) => set((x) => x.copyWith(marginRight: v))),
      slider('Extra side margin', p.gapPercent, 0, 30, 30, (v) => '${v.round()}%', (v) => set((x) => x.copyWith(gapPercent: v.roundToDouble()))),
      seg('Columns', p.columns, const {'auto': 'Auto', '1': '1', '2': '2'}, (v) => set((x) => x.copyWith(columns: v))),
      slider('Max columns', p.maxColumns.toDouble(), 1, 4, 3, (v) => '${v.round()}', (v) => set((x) => x.copyWith(maxColumns: v.round()))),
      slider('Max column width', p.maxInlineSize, 200, 2000, 36, px, (v) => set((x) => x.copyWith(maxInlineSize: v))),
      slider('Max column height', p.maxBlockSize, 400, 3000, 26, px, (v) => set((x) => x.copyWith(maxBlockSize: v))),
      sw('Scroll instead of paginate', p.scroll, (v) => set((x) => x.copyWith(scroll: v))),
    ];

    // ----------------------------------------------------------------- color
    final colorTab = <Widget>[
      row(
        'Theme',
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final t in p.colorThemes)
            ChoiceChip(
              label: Text(t.name, style: TextStyle(color: parseHex(t.foreground))),
              backgroundColor: parseHex(t.background),
              selectedColor: parseHex(t.background),
              side: BorderSide(color: (t.isDark ? p.darkTheme : p.lightTheme) == t.name ? Theme.of(context).colorScheme.primary : Colors.grey, width: 2),
              selected: (t.isDark ? p.darkTheme : p.lightTheme) == t.name,
              onSelected: (_) => set((x) => t.isDark ? x.copyWith(darkTheme: t.name) : x.copyWith(lightTheme: t.name)),
            ),
        ]),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Custom themes'),
        subtitle: const Text('Text, background and link colours'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () {
          final router = GoRouter.of(context);
          Navigator.pop(context);
          router.push('/custom-theme');
        },
      ),
      sw('Override book color', p.overrideColor, (v) => set((x) => x.copyWith(overrideColor: v)),
          subtitle: 'Off: keep the book\u2019s own text and background colours (dark themes get them corrected)'),
      heading('Images'),
      sw('Invert images in dark mode', p.invertImagesInDark, (v) => set((x) => x.copyWith(invertImagesInDark: v))),
      sw('Transparent image background', p.transparentImageBg, (v) => set((x) => x.copyWith(transparentImageBg: v)),
          subtitle: 'Turn white image backgrounds transparent'),
      heading('Background image'),
      row(
        'Image',
        Row(children: [
          Expanded(
            child: Text(p.bgImage.isEmpty ? 'None' : pth.basename(p.bgImage), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          TextButton(onPressed: _pickBackground, child: Text(p.bgImage.isEmpty ? 'Choose' : 'Change')),
          if (p.bgImage.isNotEmpty) TextButton(onPressed: () => set((x) => x.copyWith(bgImage: '')), child: const Text('Remove')),
        ]),
      ),
      if (p.bgImage.isNotEmpty) ...[
        slider('Opacity', p.bgOpacity, 0.1, 1.0, 9, pct, (v) => set((x) => x.copyWith(bgOpacity: v))),
        seg('Size', p.bgSize, const {'cover': 'Cover', 'contain': 'Contain', 'repeat': 'Tile'}, (v) => set((x) => x.copyWith(bgSize: v))),
      ],
      heading('Highlights'),
      slider('Highlight opacity', p.highlightOpacity, 0.1, 1.0, 9, pct, (v) => set((x) => x.copyWith(highlightOpacity: v))),
    ];

    // ------------------------------------------------------------------ more
    final moreTab = <Widget>[
      heading('Dialogue highlighting'),
      sw('Highlight dialogue', p.dialogueHighlight, (v) => set((x) => x.copyWith(dialogueHighlight: v)), subtitle: 'Tints text inside quotation marks'),
      colorField('Tint colour', p.dialogueColor, (v) => set((x) => x.copyWith(dialogueColor: v))),
      colorField('Text colour', p.dialogueTextColor, (v) => set((x) => x.copyWith(dialogueTextColor: v))),
      seg('Weight', p.dialogueWeight, const {'normal': 'Normal', 'slightly-heavier': 'Heavier', 'bold': 'Bold'}, (v) => set((x) => x.copyWith(dialogueWeight: v))),
      sw('Mark italic text like dialogue', p.dialogueItalic, (v) => set((x) => x.copyWith(dialogueItalic: v))),
      if (widget.hasReadaloud) ...[
        heading('Read-aloud highlight'),
        row(
          'Colour',
          Wrap(spacing: 8, children: [
            for (final e in highlightColors.entries)
              GestureDetector(
                onTap: () => set((x) => x.copyWith(readaloudColor: e.key, readaloudCustomColor: '')),
                child: CircleAvatar(
                  radius: 14,
                  backgroundColor: e.value,
                  child: p.readaloudCustomColor.isEmpty && p.readaloudColor == e.key ? const Icon(Icons.check_rounded, size: 16, color: Colors.black) : null,
                ),
              ),
          ]),
        ),
        colorField('Custom colour', p.readaloudCustomColor, (v) => set((x) => x.copyWith(readaloudCustomColor: v))),
        row(
          'Style',
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in const {
              'highlight': 'Highlight',
              'underline': 'Underline',
              'strikethrough': 'Strikethrough',
              'squiggly': 'Squiggly',
              'outline': 'Outline',
            }.entries)
              ChoiceChip(label: Text(e.value), selected: p.readaloudStyle == e.key, onSelected: (_) => set((x) => x.copyWith(readaloudStyle: e.key))),
          ]),
        ),
      ],
      heading('Reading ruler'),
      sw('Show reading ruler', p.rulerEnabled, (v) => set((x) => x.copyWith(rulerEnabled: v))),
      if (p.rulerEnabled) ...[
        seg('Style', p.rulerStyle, const {'band': 'Band', 'line': 'Line'}, (v) => set((x) => x.copyWith(rulerStyle: v))),
        slider('Position', p.rulerPosition, 5, 95, 18, (v) => '${v.round()}%', (v) => set((x) => x.copyWith(rulerPosition: v.roundToDouble()))),
        if (p.rulerStyle == 'band') ...[
          slider('Lines', p.rulerLines.toDouble(), 1, 5, 4, (v) => '${v.round()}', (v) => set((x) => x.copyWith(rulerLines: v.round()))),
          slider('Opacity', p.rulerOpacity, 0.1, 1.0, 9, pct, (v) => set((x) => x.copyWith(rulerOpacity: v))),
          row(
            'Tint',
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final c in const ['transparent', 'yellow', 'green', 'blue', 'rose'])
                ChoiceChip(label: Text(c), selected: p.rulerColor == c, onSelected: (_) => set((x) => x.copyWith(rulerColor: c))),
            ]),
          ),
        ] else ...[
          slider('Thickness', p.rulerThickness, 1, 8, 7, px, (v) => set((x) => x.copyWith(rulerThickness: v.roundToDouble()))),
          colorField('Line colour', p.rulerLineColor, (v) => set((x) => x.copyWith(rulerLineColor: v.isEmpty ? '#808080' : v))),
        ],
      ],
      heading('Header and footer'),
      sw('Show header (chapter title)', p.showHeader, (v) => set((x) => x.copyWith(showHeader: v))),
      sw('Show footer (progress)', p.showFooter, (v) => set((x) => x.copyWith(showFooter: v))),
      if (p.showHeader || p.showFooter) ...[
        slider('Text size', p.hfFontSize, 8, 20, 12, px, (v) => set((x) => x.copyWith(hfFontSize: v.roundToDouble()))),
        colorField('Text colour', p.hfColor, (v) => set((x) => x.copyWith(hfColor: v))),
      ],
      if (p.showFooter) ...[
        seg('Progress', p.progressStyle, const {'percentage': 'Percentage', 'fraction': 'Page / total'}, (v) => set((x) => x.copyWith(progressStyle: v))),
        sw('Show pages left in chapter', p.showRemainingPages, (v) => set((x) => x.copyWith(showRemainingPages: v))),
      ],
      const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Text('The header and footer sit in the page margins; raise the top or bottom margin if they touch the text.', style: TextStyle(fontSize: 12)),
      ),
      heading('Custom CSS'),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Edit custom CSS'),
        subtitle: Text(p.customCss.trim().isEmpty ? 'Not set' : '${p.customCss.trim().split('\n').length} line(s)'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _editCss(p.customCss),
      ),
    ];

    final tabs = [fontTab, layoutTab, colorTab, moreTab];

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(context).height * .75),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(children: [
              Expanded(child: Text('Reading settings', style: Theme.of(context).textTheme.titleLarge)),
              IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
            ]),
          ),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 0, label: Text('Font')),
              ButtonSegment(value: 1, label: Text('Layout')),
              ButtonSegment(value: 2, label: Text('Color')),
              ButtonSegment(value: 3, label: Text('More')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(key: ValueKey(_tab), shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              sw('Lock seeking', p.lockSeek, (v) => set((x) => x.copyWith(lockSeek: v))),
              ...tabs[_tab],
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Reset reading style'),
                onPressed: () => set((x) => x.resetReaderStyle()),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
