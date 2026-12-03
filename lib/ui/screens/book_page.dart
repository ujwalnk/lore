import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/book_cover.dart';

class BookPage extends ConsumerWidget {
  final String uuid;
  const BookPage({super.key, required this.uuid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(libraryProvider);
    final book = lib.byUuid(uuid);
    if (book == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('Book not found')));
    final dl = ref.watch(downloadsProvider);
    final theme = Theme.of(context);
    final pos = lib.positions[uuid];
    final statuses = ref.watch(statusesProvider(book.serverUuid)).valueOrNull ?? const <StatusRef>[];

    Widget link(String text, String route) => InkWell(
          onTap: () => context.push(route),
          child: Text(text, style: TextStyle(color: theme.colorScheme.primary)),
        );

    return Scaffold(
      appBar: AppBar(actions: [
        IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: () => ref.read(libraryProvider.notifier).refreshBook(book)),
      ]),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Center(
          child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (book.hasEbook || book.hasReadaloud) _tappableCover(context, ref, book, book.hasEbook ? BookFormat.ebook : BookFormat.readaloud, 150),
            if (book.hasAudiobook) ...[const SizedBox(width: 12), _tappableCover(context, ref, book, BookFormat.audiobook, 150)],
          ]),
        ),
        const SizedBox(height: 20),
        Text(book.title, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
        if (book.subtitle != null) Text(book.subtitle!, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
          for (final a in book.authors) link(a.name, '/author/${a.uuid}'),
        ]),
        if (book.narrators.isNotEmpty)
          Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
            const Text('Narrated by'),
            for (final n in book.narrators) link(n.name, '/narrator/${n.uuid}'),
          ]),
        for (final s in book.series)
          Center(child: link('${s.name}${s.position != null ? ' #${s.position!.toStringAsFixed(s.position! % 1 == 0 ? 0 : 1)}' : ''}', '/series/${s.uuid}')),
        const SizedBox(height: 16),
        if (statuses.isNotEmpty)
          Center(
            child: DropdownButton<String>(
              value: statuses.any((s) => s.uuid == book.status?.uuid) ? book.status!.uuid : null,
              hint: const Text('Status'),
              items: [for (final s in statuses) DropdownMenuItem(value: s.uuid, child: Text(s.name))],
              onChanged: (v) async {
                if (v == null) return;
                try {
                  await ref.read(libraryProvider.notifier).setStatus(book, statuses.firstWhere((s) => s.uuid == v));
                } catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to update status: $e')));
                }
              },
            ),
          ),
        if (pos?.locator.totalProgression != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: pos!.locator.totalProgression!.clamp(0, 1)),
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('${(pos.locator.totalProgression! * 100).round()}% complete', textAlign: TextAlign.center, style: theme.textTheme.bodySmall)),
        ],
        const SizedBox(height: 16),
        for (final f in BookFormat.values)
          if (book.has(f)) _FormatCard(book: book, format: f, info: dl['${book.uuid}|${f.apiName}'] ?? const DownloadInfo('NONE')),
        if (book.readaloudStatus != null && !book.hasReadaloud)
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Readaloud is ${book.readaloudStatus!.toLowerCase()} on the server.', style: theme.textTheme.bodySmall)),
        if (book.description != null) ...[
          const SizedBox(height: 16),
          Card.filled(
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              title: Text('Summary', style: theme.textTheme.titleSmall),
              dense: true,
              shape: const Border(),
              collapsedShape: const Border(),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(book.description!.replaceAll(RegExp(r'<[^>]*>'), ''))],
            ),
          ),
        ],
        if (book.tags.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(spacing: 6, children: [for (final t in book.tags) ActionChip(label: Text(t.name), onPressed: () => context.push('/tag/${t.uuid}'))]),
        ],
      ]),
    );
  }
}

class _FormatCard extends ConsumerWidget {
  final Book book;
  final BookFormat format;
  final DownloadInfo info;
  const _FormatCard({required this.book, required this.format, required this.info});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dls = ref.read(downloadsProvider.notifier);
    final icon = switch (format) {
      BookFormat.readaloud => Icons.record_voice_over_rounded,
      BookFormat.ebook => Icons.menu_book_rounded,
      BookFormat.audiobook => Icons.headphones_rounded,
    };
    Widget trailing;
    if (info.active) {
      trailing = Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 28, height: 28, child: CircularProgressIndicator(value: info.progress == 0 ? null : info.progress, strokeWidth: 3)),
        IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => dls.cancel(book, format)),
      ]);
    } else if (info.done) {
      trailing = Row(mainAxisSize: MainAxisSize.min, children: [
        FilledButton(
          onPressed: () => format == BookFormat.audiobook ? context.push('/listen/${book.uuid}') : context.push('/read/${book.uuid}?format=${format.apiName}'),
          child: Text(format == BookFormat.audiobook ? 'Listen' : 'Read'),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('Remove download?'),
                content: Text('Remove the ${format.label.toLowerCase()} from this device?'),
                actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove'))],
              ),
            );
            if (ok == true) await dls.remove(book, format);
          },
        ),
      ]);
    } else {
      trailing = FilledButton.tonalIcon(
        icon: Icon(info.status == 'ERROR' ? Icons.refresh_rounded : Icons.download_rounded),
        label: Text(info.status == 'ERROR' ? 'Retry' : 'Download'),
        onPressed: () => dls.start(book, format),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon), const SizedBox(width: 12), Expanded(child: Text(format.label, style: Theme.of(context).textTheme.titleMedium)), trailing]),
          if (info.status == 'ERROR' && info.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Download failed: ${info.error}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.error)),
            ),
        ]),
      ),
    );
  }
}

/// A cover that opens its format: audiobook cover -> player, ebook cover ->
/// reader. If that format is not downloaded yet it starts the download.
Widget _tappableCover(BuildContext context, WidgetRef ref, Book book, BookFormat format, double width) {
  return GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () {
      final info = ref.read(downloadsProvider)['${book.uuid}|${format.apiName}'];
      if (info != null && info.done) {
        context.push(format == BookFormat.audiobook ? '/listen/${book.uuid}' : '/read/${book.uuid}?format=${format.apiName}');
      } else {
        if (info == null || !info.active) ref.read(downloadsProvider.notifier).start(book, format);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Downloading the ${format.label.toLowerCase()} first\u2026')));
      }
    },
    child: BookCover(book: book, audio: format == BookFormat.audiobook, width: width),
  );
}
