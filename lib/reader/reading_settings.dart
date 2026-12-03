import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart' show parseHex;
import '../models/book.dart';
import '../models/prefs.dart';
import '../providers/providers.dart';

List<String> fontChoices(Preferences p) =>
    ['Original', 'Literata', 'Bookerly', 'OpenDyslexic', ...p.customFonts.map((f) => f['name']!)];

class ReadingSettingsSheet extends ConsumerWidget {
  final bool hasReadaloud;
  const ReadingSettingsSheet({super.key, this.hasReadaloud = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(prefsProvider);
    final set = ref.read(prefsProvider.notifier).update;

    Widget row(String label, Widget child) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [SizedBox(width: 110, child: Text(label)), Expanded(child: child)]),
        );

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .7,
      maxChildSize: .95,
      builder: (_, sc) => ListView(controller: sc, padding: const EdgeInsets.all(20), children: [
        Text('Reading settings', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        row('Theme', Wrap(spacing: 8, children: [
          for (final t in p.colorThemes)
            ChoiceChip(
              label: Text(t.name, style: TextStyle(color: parseHex(t.foreground))),
              backgroundColor: parseHex(t.background),
              selectedColor: parseHex(t.background),
              side: BorderSide(color: (t.isDark ? p.darkTheme : p.lightTheme) == t.name ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline, width: 2),
              selected: (t.isDark ? p.darkTheme : p.lightTheme) == t.name,
              onSelected: (_) => set((x) => t.isDark ? x.copyWith(darkTheme: t.name) : x.copyWith(lightTheme: t.name)),
            ),
        ])),
        row('Font', DropdownButton<String>(
          isExpanded: true,
          value: fontChoices(p).contains(p.fontFamily) ? p.fontFamily : 'Literata',
          items: [for (final f in fontChoices(p)) DropdownMenuItem(value: f, child: Text(f))],
          onChanged: (v) => set((x) => x.copyWith(fontFamily: v)),
        )),
        row('Size', Slider(min: .6, max: 2.4, divisions: 18, value: p.scale.clamp(.6, 2.4), label: '${(p.scale * 100).round()}%', onChanged: (v) => set((x) => x.copyWith(scale: v)))),
        row('Line height', Slider(min: 1.0, max: 2.2, divisions: 12, value: p.lineHeight.clamp(1.0, 2.2), label: p.lineHeight.toStringAsFixed(1), onChanged: (v) => set((x) => x.copyWith(lineHeight: v)))),
        row('Side margins', Slider(min: 0, max: 3, divisions: 12, value: p.marginH.clamp(0, 3), onChanged: (v) => set((x) => x.copyWith(marginH: v)))),
        row('Top margins', Slider(min: 0, max: 3, divisions: 12, value: p.marginV.clamp(0, 3), onChanged: (v) => set((x) => x.copyWith(marginV: v)))),
        row('Alignment', SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'left', label: Text('Left')), ButtonSegment(value: 'justify', label: Text('Justify'))],
          selected: {p.alignment},
          onSelectionChanged: (s) => set((x) => x.copyWith(alignment: s.first)),
        )),
        row('Columns', SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'auto', label: Text('Auto')), ButtonSegment(value: '1', label: Text('1')), ButtonSegment(value: '2', label: Text('2'))],
          selected: {p.columns},
          onSelectionChanged: (s) => set((x) => x.copyWith(columns: s.first)),
        )),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Scroll instead of paginate'), value: p.scroll, onChanged: (v) => set((x) => x.copyWith(scroll: v))),
        if (hasReadaloud) ...[
          const Divider(),
          row('Highlight', Wrap(spacing: 8, children: [
            for (final e in highlightColors.entries)
              GestureDetector(
                onTap: () => set((x) => x.copyWith(readaloudColor: e.key)),
                child: CircleAvatar(radius: 14, backgroundColor: e.value, child: p.readaloudColor == e.key ? const Icon(Icons.check, size: 16, color: Colors.black) : null),
              ),
          ])),
          row('Style', SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'highlight', label: Text('Highlight')), ButtonSegment(value: 'underline', label: Text('Underline'))],
            selected: {p.readaloudStyle},
            onSelectionChanged: (s) => set((x) => x.copyWith(readaloudStyle: s.first)),
          )),
        ],
      ]),
    );
  }
}
