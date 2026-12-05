import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/epub_package.dart';
import '../models/locator.dart';
import '../providers/providers.dart';

class NavigationSheet extends ConsumerStatefulWidget {
  final String bookUuid;
  final List<TocItem> toc;
  final void Function(String href) onGoToHref;
  final void Function(BookLocator) onGoToLocator;
  const NavigationSheet({super.key, required this.bookUuid, required this.toc, required this.onGoToHref, required this.onGoToLocator});
  @override
  ConsumerState<NavigationSheet> createState() => _NavigationSheetState();
}

class _NavigationSheetState extends ConsumerState<NavigationSheet> {
  List<Map<String, Object?>> bookmarks = [], highlights = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final db = ref.read(dbProvider);
    // audiobook bookmarks (audio locators) belong to the Listen screen
    final b = (await db.bookmarks(widget.bookUuid))
        .where((r) => !(BookLocator((jsonDecode(r['locator'] as String) as Map).cast()).type.startsWith('audio')))
        .toList();
    final h = await db.highlights(widget.bookUuid);
    if (mounted) setState(() { bookmarks = b; highlights = h; });
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.read(dbProvider);
    return DefaultTabController(
      length: 3,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .8,
        child: Column(children: [
          const TabBar(tabs: [Tab(text: 'Contents'), Tab(text: 'Bookmarks'), Tab(text: 'Highlights')]),
          Expanded(
            child: TabBarView(children: [
              widget.toc.isEmpty
                  ? const Center(child: Text('No table of contents'))
                  : ListView(children: [
                      for (final t in widget.toc)
                        ListTile(
                          contentPadding: EdgeInsets.only(left: 16.0 + 16 * t.level, right: 16),
                          title: Text(t.title),
                          onTap: () { Navigator.pop(context); widget.onGoToHref(t.href); },
                        ),
                    ]),
              bookmarks.isEmpty
                  ? const Center(child: Text('No bookmarks yet'))
                  : ListView(children: [
                      for (final b in bookmarks)
                        Builder(builder: (_) {
                          final loc = BookLocator(jsonDecode(b['locator'] as String));
                          return ListTile(
                            title: Text(loc.title ?? loc.href),
                            subtitle: Text('${((loc.totalProgression ?? 0) * 100).round()}%'),
                            trailing: IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () async { await db.deleteBookmark(b['uuid'] as String); _reload(); }),
                            onTap: () { Navigator.pop(context); widget.onGoToLocator(loc); },
                          );
                        }),
                    ]),
              highlights.isEmpty
                  ? const Center(child: Text('No highlights yet'))
                  : ListView(children: [
                      for (final h in highlights)
                        Builder(builder: (_) {
                          final loc = BookLocator(jsonDecode(h['locator'] as String));
                          return ListTile(
                            title: Text(loc.highlightText ?? '', maxLines: 3, overflow: TextOverflow.ellipsis),
                            subtitle: Text(loc.title ?? ''),
                            trailing: IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () async { await db.deleteHighlight(h['uuid'] as String); _reload(); }),
                            onTap: () { Navigator.pop(context); widget.onGoToLocator(loc); },
                          );
                        }),
                    ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
