import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/mini_player.dart';
import '../widgets/shelf.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(libraryProvider);
    final downloads = ref.watch(downloadsProvider);
    final servers = ref.watch(serversProvider);
    final hasPlayer = ref.watch(playerProvider.select((p) => p.hasMedia && p.format == BookFormat.audiobook));

    final onDevice = lib.books
        .where((b) => BookFormat.values.any((f) => downloads['${b.uuid}|${f.apiName}']?.done ?? false))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final collections = <String, List<Book>>{};
    final names = <String, String>{};
    for (final b in lib.books) {
      for (final c in b.collections) {
        names[c.uuid] = c.name;
        (collections[c.uuid] ??= []).add(b);
      }
    }

    return Scaffold(
      body: Stack(children: [
        SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(children: [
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
                  onPressed: () => context.push('/settings'),
                ),
              ]),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => ref.read(libraryProvider.notifier).refresh(),
                child: ListView(children: [
                  if (lib.error != null)
                    Padding(padding: const EdgeInsets.all(16), child: Text(lib.error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                  Shelf(label: 'On this device', books: onDevice, route: '/shelf/on-device'),
                  Shelf(label: 'Currently reading', books: lib.currentlyReading, route: '/shelf/currently-reading'),
                  Shelf(label: 'Next up', books: lib.nextUp, route: '/shelf/next-up'),
                  Shelf(label: 'Start reading', books: lib.startReading, route: '/shelf/start-reading'),
                  Shelf(label: 'Recently added', books: lib.recentlyAdded, route: '/shelf/recently-added'),
                  for (final e in collections.entries)
                    Shelf(label: names[e.key]!, books: e.value, route: '/collection/${e.key}'),
                  if (lib.books.isEmpty)
                    Container(
                      margin: const EdgeInsets.all(16),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('You don’t have any books available, yet!'),
                        const SizedBox(height: 8),
                        if (servers.isEmpty)
                          TextButton(onPressed: () => context.push('/server'), child: const Text('Connect to a Storyteller instance'))
                        else
                          const Text('Pull down to refresh.'),
                      ]),
                    ),
                  // Room for the floating player card so the last shelf can scroll clear of it.
                  SizedBox(height: hasPlayer ? 150 : 100),
                ]),
              ),
            ),
          ]),
        ),
        // Floating now-playing card, hovering over the library.
        const Positioned(left: 0, right: 0, bottom: 0, child: MiniPlayer()),
      ]),
    );
  }
}
