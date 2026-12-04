import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'models/book.dart';
import 'reader/reader_page.dart';
import 'ui/screens/book_page.dart';
import 'providers/providers.dart';
import 'ui/screens/home_page.dart';
import 'ui/screens/list_pages.dart';
import 'ui/screens/listen_page.dart';
import 'ui/screens/server_page.dart';
import 'ui/screens/settings_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Widget _kind(String kind, String uuid) => Consumer(builder: (context, ref, _) {
      final lib = ref.watch(libraryProvider);
      return BookListPage(title: nameFor(kind, uuid, lib), select: (l, _) => booksFor(kind, uuid, l));
    });

final router = GoRouter(
  routes: [
    GoRoute(path: '/', builder: (_, __) => const HomePage()),
    GoRoute(path: '/search', builder: (_, __) => const SearchPage()),
    GoRoute(path: '/settings', builder: (_, __) => const SettingsPage()),
    GoRoute(path: '/log', builder: (_, __) => const LogPage()),
    GoRoute(path: '/custom-theme', builder: (_, __) => const CustomThemesPage()),
    GoRoute(path: '/custom-fonts', builder: (_, __) => const CustomFontsPage()),
    GoRoute(path: '/server', builder: (_, s) => ServerPage(serverUuid: s.uri.queryParameters['uuid'])),
    GoRoute(path: '/book/:uuid', builder: (_, s) => BookPage(uuid: s.pathParameters['uuid']!)),
    GoRoute(path: '/listen/:uuid', builder: (_, s) => ListenPage(uuid: s.pathParameters['uuid']!, autoplay: s.uri.queryParameters['play'] == '1')),
    GoRoute(
      path: '/read/:uuid',
      builder: (_, s) => ReaderPage(
        uuid: s.pathParameters['uuid']!,
        format: s.uri.queryParameters['format'] == 'readaloud' ? BookFormat.readaloud : BookFormat.ebook,
        autoplay: s.uri.queryParameters['play'] == '1',
      ),
    ),
    GoRoute(
      path: '/shelf/:type',
      builder: (_, s) {
        final t = s.pathParameters['type']!;
        return BookListPage(title: shelfTitles[t] ?? t, select: (lib, dl) => shelfBooks(t, lib, dl));
      },
    ),
    for (final k in ['collection', 'series', 'author', 'narrator', 'tag'])
      GoRoute(path: '/$k/:uuid', builder: (_, s) => _kind(k, s.pathParameters['uuid']!)),
    // Deep link from the web auth flow: storyteller://settings?token=...
    GoRoute(path: '/notification.click', redirect: (_, __) => '/'),
  ],
  errorBuilder: (_, __) => const HomePage(),
);
