import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/mini_player.dart';
import '../widgets/shelf.dart';
import 'list_pages.dart' show booksFor, shelfBooks, shelfTitles;

/// Section ids used by the side menu. 'home' is the landing section;
/// 'collection:<uuid>' is one collection.
const _kHome = 'home';
const _kAll = 'all';
const _kShelfIds = ['on-device', 'next-up', 'start-reading', 'recently-added'];
const _kShelfIcons = {
  'on-device': Icons.download_done_rounded,
  'next-up': Icons.skip_next_rounded,
  'start-reading': Icons.auto_stories_rounded,
  'recently-added': Icons.new_releases_rounded,
};

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});
  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  String _section = _kHome;

  void _go(String id) {
    setState(() => _section = id);
    _scaffoldKey.currentState?.closeDrawer();
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final downloads = ref.watch(downloadsProvider);
    final servers = ref.watch(serversProvider);
    final showAll = ref.watch(prefsProvider.select((p) => p.homeShowAll));
    final hasPlayer = ref.watch(playerProvider.select((p) => p.hasMedia && p.format == BookFormat.audiobook));
    final scheme = Theme.of(context).colorScheme;

    // Collections, in order of first appearance.
    final collections = <String, List<Book>>{};
    final names = <String, String>{};
    for (final b in lib.books) {
      for (final c in b.collections) {
        names[c.uuid] = c.name;
        (collections[c.uuid] ??= []).add(b);
      }
    }
    // A collection that has since disappeared falls back to Home.
    if (_section.startsWith('collection:') && !names.containsKey(_section.substring(11))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _section = _kHome);
      });
    }

    final onDevice = shelfBooks('on-device', lib, downloads);

    // ------------------------------------------------------------ drawer
    final destinations = <(String, IconData, String)>[
      (_kHome, Icons.home_rounded, 'Home'),
      for (final id in _kShelfIds) (id, _kShelfIcons[id]!, shelfTitles[id]!),
      (_kAll, Icons.library_books_rounded, 'All books'),
    ];
    final collectionIds = [for (final id in collections.keys) 'collection:$id'];
    final order = [for (final d in destinations) d.$1, ...collectionIds];
    final selected = order.indexOf(_section);

    final drawer = NavigationDrawer(
      selectedIndex: selected < 0 ? 0 : selected,
      onDestinationSelected: (i) => _go(order[i]),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 20, 16, 12),
          child: Text('Library', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant)),
        ),
        for (final d in destinations)
          NavigationDrawerDestination(icon: Icon(d.$2), label: Text(d.$3)),
        if (collections.isNotEmpty) ...[
          const Padding(padding: EdgeInsets.fromLTRB(28, 8, 28, 8), child: Divider(height: 1)),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 16, 12),
            child: Text('Collections', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
          for (final id in collections.keys)
            NavigationDrawerDestination(icon: const Icon(Icons.folder_outlined), selectedIcon: const Icon(Icons.folder_rounded), label: Text(names[id]!)),
        ],
      ],
    );

    // -------------------------------------------------------------- body
    final bottomGap = SizedBox(height: hasPlayer ? 150 : 100);

    Widget emptyLibrary() => Container(
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('You don’t have any books available, yet!'),
            const SizedBox(height: 8),
            if (servers.isEmpty)
              TextButton(onPressed: () => context.push('/server'), child: const Text('Connect to a Storyteller instance'))
            else
              const Text('Pull down to refresh.'),
          ]),
        );

    Widget errorBanner() => lib.error == null
        ? const SizedBox.shrink()
        : Padding(padding: const EdgeInsets.all(16), child: Text(lib.error!, style: TextStyle(color: scheme.error)));

    Widget sectionTitle(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(t, style: Theme.of(context).textTheme.headlineSmall),
        );

    final List<Widget> content;
    if (_section == _kHome && showAll) {
      // Everything stacked on one screen.
      content = [
        errorBanner(),
        Shelf(label: 'On this device', books: onDevice, route: '/shelf/on-device'),
        Shelf(label: 'Currently reading', books: lib.currentlyReading, route: '/shelf/currently-reading'),
        Shelf(label: 'Next up', books: lib.nextUp, route: '/shelf/next-up'),
        Shelf(label: 'Start reading', books: lib.startReading, route: '/shelf/start-reading'),
        Shelf(label: 'Recently added', books: lib.recentlyAdded, route: '/shelf/recently-added'),
        for (final e in collections.entries) Shelf(label: names[e.key]!, books: e.value, route: '/collection/${e.key}'),
        if (lib.books.isEmpty) emptyLibrary(),
        bottomGap,
      ];
    } else if (_section == _kHome) {
      // Only what is being read right now.
      final current = lib.currentlyReading;
      content = [
        errorBanner(),
        if (current.isNotEmpty) ...[
          sectionTitle('Currently reading'),
          BookGrid(books: current, embedded: true),
        ] else if (lib.books.isEmpty)
          emptyLibrary()
        else
          _NothingInProgress(onBrowse: _go),
        bottomGap,
      ];
    } else {
      final List<Book> books;
      final String title;
      if (_section == _kAll) {
        books = shelfBooks('recently-added', lib, downloads);
        title = 'All books';
      } else if (_section.startsWith('collection:')) {
        final id = _section.substring(11);
        books = booksFor('collection', id, lib);
        title = names[id] ?? 'Collection';
      } else {
        books = shelfBooks(_section, lib, downloads);
        title = shelfTitles[_section] ?? _section;
      }
      content = [
        errorBanner(),
        sectionTitle(title),
        if (books.isEmpty)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Nothing here yet')))
        else
          BookGrid(books: books, embedded: true),
        bottomGap,
      ];
    }

    return PopScope(
      canPop: _section == _kHome,
      // Back from a section returns to Home before leaving the app.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _section = _kHome);
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawer: drawer,
        body: Stack(children: [
          SafeArea(
            bottom: false,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 0),
                child: Row(children: [
                  IconButton(
                    icon: const Icon(Icons.menu_rounded),
                    tooltip: 'Menu',
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => context.push('/search'),
                      child: const AbsorbPointer(
                        child: SearchBar(hintText: 'Search your library', leading: Icon(Icons.search_rounded)),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.settings_rounded),
                    tooltip: 'Settings',
                    onPressed: () => context.push('/settings'),
                  ),
                ]),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => ref.read(libraryProvider.notifier).refresh(),
                  child: ListView(children: content),
                ),
              ),
            ]),
          ),
          // Floating now-playing card, hovering over the library.
          const Positioned(left: 0, right: 0, bottom: 0, child: MiniPlayer()),
        ]),
      ),
    );
  }
}

/// Shown on Home (sections mode) when no book is marked as being read.
class _NothingInProgress extends StatelessWidget {
  final void Function(String section) onBrowse;
  const _NothingInProgress({required this.onBrowse});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 0),
      child: Column(children: [
        Icon(Icons.auto_stories_rounded, size: 56, color: scheme.primary),
        const SizedBox(height: 16),
        Text('Nothing in progress', style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text('Books you start reading or listening to show up here.',
            textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 20),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton.tonal(onPressed: () => onBrowse('start-reading'), child: const Text('Start reading')),
          OutlinedButton(onPressed: () => onBrowse(_kAll), child: const Text('All books')),
        ]),
      ]),
    );
  }
}
