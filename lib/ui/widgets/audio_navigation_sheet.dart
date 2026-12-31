import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../models/locator.dart';
import '../../providers/providers.dart';
import 'mini_player.dart' show fmtDuration;

/// Chapters + bookmarks of the audiobook that is loaded in the player.
///
/// Chapters are the audiobook's tracks merged with the chapters of the
/// readaloud ebook (TOC / spine) when that is downloaded. Bookmarks are shared
/// with the reader: audio bookmarks play from that spot, ebook bookmarks are
/// mapped onto the audio through the readaloud's sentence timings.
class AudioNavigationSheet extends ConsumerStatefulWidget {
  final Book book;
  const AudioNavigationSheet({super.key, required this.book});
  @override
  ConsumerState<AudioNavigationSheet> createState() => _AudioNavigationSheetState();
}

class _AudioNavigationSheetState extends ConsumerState<AudioNavigationSheet> {
  List<Map<String, Object?>> _bookmarks = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final rows = await ref.read(dbProvider).bookmarks(widget.book.uuid);
    if (mounted) setState(() => _bookmarks = rows);
  }

  Future<void> _add() async {
    await ref.read(playerProvider.notifier).addBookmark();
    await _reload();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bookmark added'), duration: Duration(seconds: 1)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(playerProvider);
    final ctl = ref.read(playerProvider.notifier);
    final theme = Theme.of(context);
    final total = ctl.overallDuration;
    final current = ctl.chapterIndexAt(ctl.overallPosition);
    final chapters = st.chapters;
    final atSpeed = ref.watch(prefsProvider.select((p) => p.timeAtSpeed));
    String time(Duration d) => fmtDuration(atSpeed ? d * (1 / st.speed) : d);

    final chapterList = chapters.isEmpty
        ? const Center(child: Text('No chapters'))
        : ListView.builder(
            controller: ScrollController(initialScrollOffset: (current - 2).clamp(0, chapters.length) * 72.0),
            itemExtent: 72,
            itemCount: chapters.length,
            itemBuilder: (_, i) {
              final c = chapters[i];
              final end = i + 1 < chapters.length ? chapters[i + 1].start : total;
              return ListTile(
                selected: i == current,
                selectedTileColor: theme.colorScheme.primaryContainer,
                selectedColor: theme.colorScheme.onPrimaryContainer,
                leading: i == current ? const Icon(Icons.play_arrow_rounded) : const SizedBox(width: 24),
                title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: i == current ? const TextStyle(fontWeight: FontWeight.w700) : null),
                subtitle: Text('${time(c.start)} · ${time(end - c.start)}'),
                trailing: c.source == ChapterSource.track ? null : Icon(Icons.menu_book_rounded, size: 18, color: theme.hintColor),
                onTap: () {
                  ctl.seekOverall(c.start);
                  Navigator.pop(context);
                },
              );
            },
          );

    final bookmarkList = _bookmarks.isEmpty
        ? const Center(child: Text('No bookmarks yet'))
        : ListView(children: [
            for (final b in _bookmarks)
              Builder(builder: (_) {
                final loc = BookLocator((jsonDecode(b['locator'] as String) as Map).cast());
                final at = ctl.overallTimeOf(loc);
                final isAudio = loc.type.startsWith('audio');
                return ListTile(
                  leading: Icon(isAudio ? Icons.headphones_rounded : Icons.menu_book_rounded),
                  title: Text(loc.title ?? loc.href, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(at != null ? fmtDuration(at) : '${((loc.totalProgression ?? 0) * 100).round()}% of the book'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () async {
                      await ref.read(dbProvider).deleteBookmark(b['uuid'] as String);
                      _reload();
                    },
                  ),
                  onTap: () {
                    ctl.seekToLocator(loc);
                    Navigator.pop(context);
                  },
                );
              }),
          ]);

    return DefaultTabController(
      length: 2,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .75,
        child: Column(children: [
          Row(children: [
            const Expanded(child: TabBar(tabs: [Tab(text: 'Chapters'), Tab(text: 'Bookmarks')])),
            IconButton(tooltip: 'Add bookmark', icon: const Icon(Icons.bookmark_add_rounded), onPressed: st.hasMedia ? _add : null),
          ]),
          Expanded(child: TabBarView(children: [chapterList, bookmarkList])),
        ]),
      ),
    );
  }
}
