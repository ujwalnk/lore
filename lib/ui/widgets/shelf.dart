import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/book.dart';
import '../../providers/providers.dart';
import 'book_cover.dart';
import 'open_book.dart';

/// Small badge row showing which formats are on-device.
class DownloadBadge extends ConsumerWidget {
  final Book book;
  const DownloadBadge({super.key, required this.book});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(downloadsProvider);
    final has = BookFormat.values.any((f) => book.has(f) && (d['${book.uuid}|${f.apiName}']?.done ?? false));
    if (!has) return const SizedBox.shrink();
    return const Icon(Icons.download_done_rounded, size: 16);
  }
}

class BookTile extends ConsumerWidget {
  final Book book;
  final double width;
  const BookTile({super.key, required this.book, this.width = 120});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void quickOpen({required bool longPress}) {
      final audioOnLongPress = ref.read(prefsProvider).longPressOpens == 'audiobook';
      openBook(context, ref, book, audio: longPress == audioOnLongPress);
    }

    return InkWell(
      onTap: () => context.push('/book/${book.uuid}'),
      onLongPress: () => quickOpen(longPress: true),
      onDoubleTap: () => quickOpen(longPress: false),
      child: SizedBox(
        width: width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(children: [
            BookCover(book: book, width: width),
            Positioned(right: 4, bottom: 4, child: DownloadBadge(book: book)),
          ]),
          const SizedBox(height: 6),
          Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
          Text(book.authorLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

class Shelf extends StatelessWidget {
  final String label;
  final List<Book> books;
  final String? route;
  const Shelf({super.key, required this.label, required this.books, this.route});
  @override
  Widget build(BuildContext context) {
    if (books.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: InkWell(
          onTap: route == null ? null : () => context.push(route!),
          child: Row(children: [
            Expanded(child: Text(label, style: Theme.of(context).textTheme.titleLarge)),
            if (route != null) const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      ),
      SizedBox(
        height: 120 * 352 / 232 + 56,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          scrollDirection: Axis.horizontal,
          itemCount: books.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => BookTile(book: books[i]),
        ),
      ),
    ]);
  }
}

class BookGrid extends StatelessWidget {
  final List<Book> books;

  /// Set when the grid sits inside another scroll view (e.g. the home list).
  final bool embedded;
  final EdgeInsetsGeometry padding;
  const BookGrid({super.key, required this.books, this.embedded = false, this.padding = const EdgeInsets.all(16)});
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final cols = (w / 130).floor().clamp(2, 8);
    return GridView.builder(
      padding: padding,
      shrinkWrap: embedded,
      physics: embedded ? const NeverScrollableScrollPhysics() : null,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols, crossAxisSpacing: 12, mainAxisSpacing: 16, childAspectRatio: 0.45),
      itemCount: books.length,
      itemBuilder: (_, i) => BookTile(book: books[i], width: double.infinity),
    );
  }
}
