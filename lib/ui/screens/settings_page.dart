import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../core/theme.dart';
import '../../models/prefs.dart';
import '../../providers/providers.dart';
import '../../models/book.dart';
import '../widgets/speed_control.dart';
import '../widgets/skip_button.dart';
import '../../providers/last_opened.dart';
import '../../reader/reader_page.dart' show ensureFontsDir;

const _tilePad = EdgeInsets.symmetric(horizontal: 20);

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(prefsProvider);
    final set = ref.read(prefsProvider.notifier).update;
    final servers = ref.watch(serversProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: CustomScrollView(slivers: [
        const SliverAppBar.large(title: Text('Settings')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          sliver: SliverList.list(children: [
            // ---------------------------------------------------------- servers
            _SettingsCard(icon: Icons.cloud_rounded, title: 'Servers', children: [
              if (servers.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text('No server connected yet.', style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
              for (final s in servers)
                ListTile(
                  contentPadding: _tilePad,
                  leading: CircleAvatar(
                    backgroundColor: scheme.secondaryContainer,
                    foregroundColor: scheme.onSecondaryContainer,
                    child: Text(Uri.parse(s.baseUrl).host.isEmpty ? '?' : Uri.parse(s.baseUrl).host[0].toUpperCase()),
                  ),
                  title: Text(Uri.parse(s.baseUrl).host),
                  subtitle: (s.username ?? '').isEmpty ? null : Text(s.username!),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: const Icon(Icons.login_rounded), tooltip: 'Log in again', onPressed: () => context.push('/server?uuid=${s.uuid}')),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      tooltip: 'Remove server',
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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(icon: const Icon(Icons.add_rounded), label: const Text('Add server'), onPressed: () => context.push('/server')),
                ),
              ),
            ]),

            // -------------------------------------------------------- appearance
            _SettingsCard(icon: Icons.palette_rounded, title: 'Appearance', children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('App theme', style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'auto', icon: Icon(Icons.brightness_auto_rounded), label: Text('Auto')),
                        ButtonSegment(value: 'on', icon: Icon(Icons.dark_mode_rounded), label: Text('Dark')),
                        ButtonSegment(value: 'off', icon: Icon(Icons.light_mode_rounded), label: Text('Light')),
                      ],
                      selected: {prefs.darkMode},
                      onSelectionChanged: (v) => set((x) => x.copyWith(darkMode: v.first)),
                    ),
                  ),
                ]),
              ),
              SwitchListTile(
                contentPadding: _tilePad,
                secondary: const Icon(Icons.wallpaper_rounded),
                title: const Text('Dynamic colour'),
                subtitle: const Text('Match the app to your wallpaper (Android 12+)'),
                value: prefs.dynamicColor,
                onChanged: (v) => set((x) => x.copyWith(dynamicColor: v)),
              ),
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Light reader theme'),
                trailing: _Picker(
                  value: prefs.colorThemes.any((t) => t.name == prefs.lightTheme && !t.isDark) ? prefs.lightTheme : null,
                  options: [for (final t in prefs.colorThemes.where((t) => !t.isDark)) t.name],
                  onChanged: (v) => set((x) => x.copyWith(lightTheme: v)),
                ),
              ),
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Dark reader theme'),
                trailing: _Picker(
                  value: prefs.colorThemes.any((t) => t.name == prefs.darkTheme && t.isDark) ? prefs.darkTheme : null,
                  options: [for (final t in prefs.colorThemes.where((t) => t.isDark)) t.name],
                  onChanged: (v) => set((x) => x.copyWith(darkTheme: v)),
                ),
              ),
              ListTile(
                contentPadding: _tilePad,
                leading: const Icon(Icons.format_paint_rounded),
                title: const Text('Custom themes'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/custom-theme'),
              ),
              ListTile(
                contentPadding: _tilePad,
                leading: const Icon(Icons.font_download_rounded),
                title: const Text('Custom fonts'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/custom-fonts'),
              ),
            ]),

            // ----------------------------------------------------------- library
            _SettingsCard(icon: Icons.space_dashboard_rounded, title: 'Library', children: [
              SwitchListTile(
                contentPadding: _tilePad,
                title: const Text('Show everything on the home screen'),
                subtitle: Text(prefs.homeShowAll
                    ? 'All shelves are stacked on the home screen'
                    : 'Home shows only what you\u2019re reading. Other shelves are in the side menu'),
                value: prefs.homeShowAll,
                onChanged: (v) => set((x) => x.copyWith(homeShowAll: v)),
              ),
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Long press on a book opens'),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'ebook', label: Text('Ebook')),
                        ButtonSegment(value: 'audiobook', label: Text('Audiobook')),
                      ],
                      selected: {prefs.longPressOpens},
                      onSelectionChanged: (s) => set((x) => x.copyWith(longPressOpens: s.first)),
                    ),
                    const SizedBox(height: 6),
                    Text('Double tap opens the ${prefs.longPressOpens == 'ebook' ? 'audiobook' : 'ebook'}'),
                  ]),
                ),
              ),
            ]),

            // ---------------------------------------------------------- playback
            _SettingsCard(icon: Icons.headphones_rounded, title: 'Playback', children: [
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Audiobook speed'),
                subtitle: SpeedControl(value: prefs.audioSpeed, onChanged: (v) => applySpeed(ref, BookFormat.audiobook, v)),
              ),
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Readaloud speed'),
                subtitle: SpeedControl(value: prefs.readaloudSpeed, onChanged: (v) => applySpeed(ref, BookFormat.readaloud, v)),
              ),
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Rewind button'),
                subtitle: _SecondsControl(value: prefs.skipBackSeconds, onChanged: (v) => set((x) => x.copyWith(skipBackSeconds: v))),
              ),
              ListTile(
                contentPadding: _tilePad,
                title: const Text('Forward button'),
                subtitle: _SecondsControl(value: prefs.skipForwardSeconds, onChanged: (v) => set((x) => x.copyWith(skipForwardSeconds: v))),
              ),
              SwitchListTile(
                title: const Text('Lock seeking'),
                subtitle: const Text('Ignore dragging the progress bar and long-press to seek'),
                value: prefs.lockSeek,
                onChanged: (v) => set((x) => x.copyWith(lockSeek: v)),
              ),
              SwitchListTile(
                title: const Text('Show times at current speed'),
                subtitle: const Text('Off: original audiobook length'),
                value: prefs.timeAtSpeed,
                onChanged: (v) => set((x) => x.copyWith(timeAtSpeed: v)),
              ),
              SwitchListTile(
                contentPadding: _tilePad,
                title: const Text('Automatic rewind'),
                value: prefs.rewindEnabled,
                onChanged: (v) => set((x) => x.copyWith(rewindEnabled: v)),
              ),
              if (prefs.rewindEnabled) ...[
                ListTile(
                  contentPadding: _tilePad,
                  title: const Text('After interruption'),
                  subtitle: Slider(min: 0, max: 30, divisions: 30, value: prefs.rewindAfterInterruption.toDouble(), label: '${prefs.rewindAfterInterruption}s', onChanged: (v) => set((x) => x.copyWith(rewindAfterInterruption: v.round()))),
                  trailing: Text('${prefs.rewindAfterInterruption}s'),
                ),
                ListTile(
                  contentPadding: _tilePad,
                  title: const Text('After a long break'),
                  subtitle: Slider(min: 0, max: 60, divisions: 60, value: prefs.rewindAfterBreak.toDouble(), label: '${prefs.rewindAfterBreak}s', onChanged: (v) => set((x) => x.copyWith(rewindAfterBreak: v.round()))),
                  trailing: Text('${prefs.rewindAfterBreak}s'),
                ),
              ],
            ]),

            // ----------------------------------------------------------- startup
            _SettingsCard(icon: Icons.history_rounded, title: 'Startup', children: [
              SwitchListTile(
                contentPadding: _tilePad,
                title: const Text('Open last book'),
                subtitle: const Text('Skip the library and go straight back to your book'),
                value: prefs.openLastBook,
                onChanged: (v) => set((x) => x.copyWith(openLastBook: v)),
              ),
              if (prefs.openLastBook)
                for (final o in const [
                  (kLastModeEbook, 'Open the last book as ebook'),
                  (kLastModeAudiobook, 'Open the last book as audiobook'),
                  (kLastModeLast, 'Open the last book in the last opened format'),
                ])
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 36, right: 20),
                    selected: prefs.openLastBookMode == o.$1,
                    leading: Icon(prefs.openLastBookMode == o.$1 ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded),
                    title: Text(o.$2),
                    onTap: () => set((x) => x.copyWith(openLastBookMode: o.$1)),
                  ),
            ]),

            // ----------------------------------------------------------- support
            _SettingsCard(icon: Icons.help_outline_rounded, title: 'Support', children: [
              ListTile(
                contentPadding: _tilePad,
                leading: const Icon(Icons.bug_report_rounded),
                title: const Text('Logs'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/log'),
              ),
              const ListTile(
                contentPadding: _tilePad,
                leading: Icon(Icons.info_outline_rounded),
                title: Text('Storyteller'),
                subtitle: Text('Flutter client 2.12.0'),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Seconds slider (1 s steps) with fine -/+ buttons, for the skip buttons.
class _SecondsControl extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _SecondsControl({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(kMinSkipSeconds, kMaxSkipSeconds).toInt();
    return Row(children: [
      IconButton(icon: const Icon(Icons.remove_rounded), tooltip: '-1 s', onPressed: v <= kMinSkipSeconds ? null : () => onChanged(v - 1)),
      Expanded(
        child: Slider(
          min: kMinSkipSeconds.toDouble(),
          max: kMaxSkipSeconds.toDouble(),
          divisions: kMaxSkipSeconds - kMinSkipSeconds,
          value: v.toDouble(),
          label: '$v s',
          onChanged: (x) => onChanged(x.round()),
        ),
      ),
      IconButton(icon: const Icon(Icons.add_rounded), tooltip: '+1 s', onPressed: v >= kMaxSkipSeconds ? null : () => onChanged(v + 1)),
      SizedBox(width: 48, child: Text('$v s', textAlign: TextAlign.end)),
    ]);
  }
}

/// A settings section: a rounded tonal card with an icon badge and title.
class _SettingsCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<Widget> children;
  const _SettingsCard({required this.icon, required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      color: scheme.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                child: Icon(icon, size: 20, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            ]),
          ),
          ...children,
        ]),
      ),
    );
  }
}

/// Tonal pill that opens a menu; replaces the plain underlined dropdowns.
class _Picker extends StatelessWidget {
  final String? value;
  final List<String> options;
  final ValueChanged<String> onChanged;
  const _Picker({required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      initialValue: value,
      onSelected: onChanged,
      itemBuilder: (_) => [for (final o in options) PopupMenuItem(value: o, child: Text(o))],
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
        decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(value ?? 'Select', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onSecondaryContainer)),
          Icon(Icons.arrow_drop_down_rounded, size: 20, color: scheme.onSecondaryContainer),
        ]),
      ),
    );
  }
}

class LogPage extends StatelessWidget {
  const LogPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Logs'), actions: [
          IconButton(
            icon: const Icon(Icons.copy_all_rounded),
            tooltip: 'Copy all logs',
            onPressed: () async {
              // Oldest first, like a normal log file.
              final text = LogBuffer.lines.join('\n');
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Copied ${LogBuffer.lines.length} log lines')));
              }
            },
          ),
        ]),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          for (final l in LogBuffer.lines.reversed) SelectableText(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
        ]),
      );
}

class CustomThemesPage extends ConsumerWidget {
  const CustomThemesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(prefsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Custom themes'), actions: [
        IconButton(icon: const Icon(Icons.add_rounded), onPressed: () => _edit(context, ref, null)),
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
                    icon: const Icon(Icons.delete_outline_rounded),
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
    final link = TextEditingController(text: existing?.link ?? '');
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
            const SizedBox(height: 8),
            TextField(controller: link, decoration: const InputDecoration(labelText: 'Link color (#RRGGBB, optional)')),
            SwitchListTile(title: const Text('Dark theme'), value: dark, onChanged: (v) => setS(() => dark = v)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                final t = ColorTheme(name.text.trim(), toHex(parseHex(fg.text)), toHex(parseHex(bg.text, fallback: Colors.white)), dark,
                    link.text.trim().isEmpty ? '' : toHex(parseHex(link.text)));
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
          icon: const Icon(Icons.add_rounded),
          onPressed: () async {
            final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['ttf', 'otf']);
            final path = (r.isEmpty) ? null : r.first.path;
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
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () async {
                      final dir = await ensureFontsDir();
                      final file = File(p.join(dir, f['filename']!));
                      if (await file.exists()) await file.delete();
                      ref.read(prefsProvider.notifier).update((x) => x.copyWith(
                          customFonts: x.customFonts.where((e) => e['name'] != f['name']).toList(),
                          serifFont: x.serifFont == f['name'] ? 'EB Garamond' : x.serifFont,
                          sansFont: x.sansFont == f['name'] ? 'Roboto' : x.sansFont,
                          monoFont: x.monoFont == f['name'] ? 'Courier New' : x.monoFont));
                    },
                  ),
                ),
            ]),
    );
  }
}