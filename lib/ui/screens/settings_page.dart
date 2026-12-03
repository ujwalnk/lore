import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import 'package:flutter/services.dart';

import '../../core/theme.dart' show parseHex, toHex;
import '../../models/prefs.dart';
import '../../providers/providers.dart';
import '../../reader/reader_page.dart' show ensureFontsDir;

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(prefsProvider);
    final set = ref.read(prefsProvider.notifier).update;
    final servers = ref.watch(serversProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(children: [
        const _Header('Servers'),
        for (final s in servers)
          ListTile(
            title: Text(Uri.parse(s.baseUrl).host),
            subtitle: Text(s.username ?? ''),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(icon: const Icon(Icons.login), tooltip: 'Log in again', onPressed: () => context.push('/server?uuid=${s.uuid}')),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Remove server?'),
                      content: const Text('Downloaded books from this server will be forgotten.'),
                      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove'))],
                    ),
                  );
                  if (ok == true) await ref.read(serversProvider.notifier).remove(s.uuid);
                },
              ),
            ]),
          ),
        ListTile(leading: const Icon(Icons.add), title: const Text('Add server'), onTap: () => context.push('/server')),
        const Divider(),
        const _Header('Appearance'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'auto', icon: Icon(Icons.brightness_auto_outlined), label: Text('Auto')),
              ButtonSegment(value: 'off', icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
              ButtonSegment(value: 'on', icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
            ],
            selected: {prefs.darkMode},
            onSelectionChanged: (s) => set((x) => x.copyWith(darkMode: s.first)),
          ),
        ),
        SwitchListTile(
          title: const Text('Dynamic colour'),
          subtitle: const Text('Use your wallpaper colours (Android 12+)'),
          value: prefs.dynamicColor,
          onChanged: (v) => set((x) => x.copyWith(dynamicColor: v)),
        ),
        const _Header('Reader'),
        ListTile(
          title: const Text('Light reader theme'),
          subtitle: const Text('Applies only while reading a book'),
          trailing: DropdownButton<String>(
            value: prefs.colorThemes.any((t) => t.name == prefs.lightTheme && !t.isDark) ? prefs.lightTheme : null,
            items: [for (final t in prefs.colorThemes.where((t) => !t.isDark)) DropdownMenuItem(value: t.name, child: Text(t.name))],
            onChanged: (v) => set((x) => x.copyWith(lightTheme: v)),
          ),
        ),
        ListTile(
          title: const Text('Dark reader theme'),
          trailing: DropdownButton<String>(
            value: prefs.colorThemes.any((t) => t.name == prefs.darkTheme && t.isDark) ? prefs.darkTheme : null,
            items: [for (final t in prefs.colorThemes.where((t) => t.isDark)) DropdownMenuItem(value: t.name, child: Text(t.name))],
            onChanged: (v) => set((x) => x.copyWith(darkTheme: v)),
          ),
        ),
        ListTile(title: const Text('Custom themes'), trailing: const Icon(Icons.chevron_right), onTap: () => context.push('/custom-theme')),
        ListTile(title: const Text('Custom fonts'), trailing: const Icon(Icons.chevron_right), onTap: () => context.push('/custom-fonts')),
        const Divider(),
        const _Header('Playback'),
        SwitchListTile(title: const Text('Automatic rewind'), value: prefs.rewindEnabled, onChanged: (v) => set((x) => x.copyWith(rewindEnabled: v))),
        if (prefs.rewindEnabled) ...[
          ListTile(
            title: const Text('After interruption'),
            subtitle: Slider(min: 0, max: 30, divisions: 30, value: prefs.rewindAfterInterruption.toDouble(), label: '${prefs.rewindAfterInterruption}s', onChanged: (v) => set((x) => x.copyWith(rewindAfterInterruption: v.round()))),
          ),
          ListTile(
            title: const Text('After a long break'),
            subtitle: Slider(min: 0, max: 60, divisions: 60, value: prefs.rewindAfterBreak.toDouble(), label: '${prefs.rewindAfterBreak}s', onChanged: (v) => set((x) => x.copyWith(rewindAfterBreak: v.round()))),
          ),
        ],
        const Divider(),
        const _Header('Support'),
        ListTile(title: const Text('Logs'), trailing: const Icon(Icons.chevron_right), onTap: () => context.push('/log')),
        const ListTile(title: Text('Storyteller'), subtitle: Text('Flutter client 2.12.0')),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

class LogPage extends StatefulWidget {
  const LogPage({super.key});
  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  @override
  Widget build(BuildContext context) {
    final lines = LogBuffer.lines.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Logs'), actions: [
        IconButton(icon: const Icon(Icons.refresh), tooltip: 'Refresh', onPressed: () => setState(() {})),
        IconButton(
          icon: const Icon(Icons.copy_all_outlined),
          tooltip: 'Copy all',
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: LogBuffer.lines.join('\n')));
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Logs copied')));
          },
        ),
        IconButton(icon: const Icon(Icons.delete_sweep_outlined), tooltip: 'Clear', onPressed: () => setState(LogBuffer.lines.clear)),
      ]),
      body: lines.isEmpty
          ? const Center(child: Text('No log entries yet'))
          : ListView(padding: const EdgeInsets.all(12), children: [
              for (final l in lines) SelectableText(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
            ]),
    );
  }
}

class CustomThemesPage extends ConsumerWidget {
  const CustomThemesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(prefsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Custom themes'), actions: [
        IconButton(icon: const Icon(Icons.add), onPressed: () => _edit(context, ref, null)),
      ]),
      body: ListView(children: [
        for (final t in prefs.colorThemes)
          ListTile(
            leading: CircleAvatar(backgroundColor: parseHex(t.background, fallback: Colors.white), child: Text('A', style: TextStyle(color: parseHex(t.foreground)))),
            title: Text(t.name),
            subtitle: Text(t.isDark ? 'Dark' : 'Light'),
            onTap: Preferences.defaultThemes.any((d) => d.name == t.name) ? null : () => _edit(context, ref, t),
            trailing: Preferences.defaultThemes.any((d) => d.name == t.name)
                ? null
                : IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => ref.read(prefsProvider.notifier).update((x) => x.copyWith(colorThemes: x.colorThemes.where((e) => e.name != t.name).toList())),
                  ),
          ),
      ]),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, ColorTheme? existing) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final fg = TextEditingController(text: existing?.foreground ?? '#212529');
    final bg = TextEditingController(text: existing?.background ?? '#FFFFFF');
    var dark = existing?.isDark ?? false;
    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(existing == null ? 'New theme' : 'Edit theme'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 8),
            TextField(controller: fg, decoration: const InputDecoration(labelText: 'Text color (#RRGGBB)')),
            const SizedBox(height: 8),
            TextField(controller: bg, decoration: const InputDecoration(labelText: 'Background (#RRGGBB)')),
            SwitchListTile(title: const Text('Dark theme'), value: dark, onChanged: (v) => setS(() => dark = v)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                final t = ColorTheme(name.text.trim(), toHex(parseHex(fg.text)), toHex(parseHex(bg.text, fallback: Colors.white)), dark);
                ref.read(prefsProvider.notifier).update((x) => x.copyWith(
                    colorThemes: [...x.colorThemes.where((e) => e.name != (existing?.name ?? t.name) && e.name != t.name), t]));
                Navigator.pop(c);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

class CustomFontsPage extends ConsumerWidget {
  const CustomFontsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(prefsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Custom fonts'), actions: [
        IconButton(
          icon: const Icon(Icons.add),
          onPressed: () async {
            final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['ttf', 'otf']);
            final path = (r == null || r.isEmpty) ? null : r.first.path;
            if (path == null) return;
            final dir = await ensureFontsDir();
            final filename = p.basename(path);
            await File(path).copy(p.join(dir, filename));
            final name = p.basenameWithoutExtension(filename);
            ref.read(prefsProvider.notifier).update((x) => x.copyWith(
                customFonts: [...x.customFonts.where((f) => f['name'] != name), {'name': name, 'filename': filename}]));
          },
        ),
      ]),
      body: prefs.customFonts.isEmpty
          ? const Center(child: Text('Add a .ttf or .otf font to use it in the reader'))
          : ListView(children: [
              for (final f in prefs.customFonts)
                ListTile(
                  title: Text(f['name']!),
                  subtitle: Text(f['filename']!),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final dir = await ensureFontsDir();
                      final file = File(p.join(dir, f['filename']!));
                      if (await file.exists()) await file.delete();
                      ref.read(prefsProvider.notifier).update((x) => x.copyWith(
                          customFonts: x.customFonts.where((e) => e['name'] != f['name']).toList(),
                          fontFamily: x.fontFamily == f['name'] ? 'Bookerly' : x.fontFamily));
                    },
                  ),
                ),
            ]),
    );
  }
}
