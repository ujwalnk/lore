import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/shelf.dart';

/// Generic "grid of books" page used by shelves, collections, series,
/// authors, narrators and tags.
class BookListPage extends ConsumerWidget {
  final String title;
  final List<Book> Function(LibraryState lib, Map<String, DownloadInfo> dl) select;
  const BookListPage({super.key, required this.title, required this.select});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(libraryProvider);
    final dl = ref.watch(downloadsProvider);
    final books = select(lib, dl);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: books.isEmpty ? const Center(child: Text('Nothing here yet')) : BookGrid(books: books),
    );
  }
}

const shelfTitles = {
  'on-device': 'On this device',
  'currently-reading': 'Currently reading',
  'next-up': 'Next up',
  'start-reading': 'Start reading',
  'recently-added': 'Recently added',
};

List<Book> shelfBooks(String type, LibraryState lib, Map<String, DownloadInfo> dl) {
  switch (type) {
    case 'on-device':
      return lib.books.where((b) => BookFormat.values.any((f) => dl['${b.uuid}|${f.apiName}']?.done ?? false)).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    case 'currently-reading':
      return lib.currentlyReading;
    case 'next-up':
      return lib.nextUp;
    case 'start-reading':
      return lib.startReading;
    default:
      return [...lib.books]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }
}

/// kind: collection | series | author | narrator | tag
List<Book> booksFor(String kind, String uuid, LibraryState lib) {
  bool match(Book b) => switch (kind) {
        'collection' => b.collections.any((c) => c.uuid == uuid),
        'series' => b.series.any((s) => s.uuid == uuid),
        'author' => b.authors.any((c) => c.uuid == uuid),
        'narrator' => b.narrators.any((c) => c.uuid == uuid),
        'tag' => b.tags.any((t) => t.uuid == uuid),
        _ => false,
      };
  final r = lib.books.where(match).toList();
  if (kind == 'series') {
    double pos(Book b) => b.series.firstWhere((s) => s.uuid == uuid).position ?? 0;
    r.sort((a, b) => pos(a).compareTo(pos(b)));
  }
  return r;
}

String nameFor(String kind, String uuid, LibraryState lib) {
  for (final b in lib.books) {
    switch (kind) {
      case 'collection':
        for (final c in b.collections) { if (c.uuid == uuid) return c.name; }
      case 'series':
        for (final c in b.series) { if (c.uuid == uuid) return c.name; }
      case 'author':
        for (final c in b.authors) { if (c.uuid == uuid) return c.name; }
      case 'narrator':
        for (final c in b.narrators) { if (c.uuid == uuid) return c.name; }
      case 'tag':
        for (final c in b.tags) { if (c.uuid == uuid) return c.name; }
    }
  }
  return kind;
}

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final needle = q.trim().toLowerCase();
    final results = needle.isEmpty
        ? <Book>[]
        : lib.books.where((b) {
            final hay = [b.title, b.subtitle ?? '', ...b.authors.map((a) => a.name), ...b.narrators.map((a) => a.name), ...b.series.map((s) => s.name)].join(' ').toLowerCase();
            return hay.contains(needle);
          }).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search', border: InputBorder.none, filled: false), onChanged: (v) => setState(() => q = v)),
      ),
      body: results.isEmpty ? Center(child: Text(needle.isEmpty ? 'Search your library' : 'No results')) : BookGrid(books: results),
    );
  }
}
