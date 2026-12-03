import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/book_cover.dart';
import '../widgets/format_switch.dart' show routeFor;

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
    final scheme = theme.colorScheme;
    final summary = book.description?.replaceAll(RegExp(r'<[^>]*>'), '').trim();

    return Scaffold(
      appBar: AppBar(
        // The title lives here (up to two lines) instead of under a big cover.
        title: Text(
          book.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.15),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: () => ref.read(libraryProvider.notifier).refreshBook(book),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        _Header(book: book, progress: lib.positions[uuid]?.locator.totalProgression),
        const SizedBox(height: 14),
        for (final f in BookFormat.values)
          if (book.has(f)) _FormatCard(book: book, format: f, info: dl['${book.uuid}|${f.apiName}'] ?? const DownloadInfo('NONE')),
        if (book.readaloudStatus != null && !book.hasReadaloud)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Row(children: [
              Icon(Icons.info_outline_rounded, size: 16, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(child: Text('Readaloud is ${book.readaloudStatus!.toLowerCase()} on the server.', style: theme.textTheme.bodySmall)),
            ]),
          ),
        if (summary != null && summary.isNotEmpty) ...[
          const SizedBox(height: 14),
          _Summary(text: summary),
        ],
        if (book.tags.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, children: [
            for (final t in book.tags)
              ActionChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: Text(t.name),
                onPressed: () => context.push('/tag/${t.uuid}'),
              ),
          ]),
        ],
      ]),
    );
  }
}

// ------------------------------------------------------------------ header
/// Covers on the left, everything else about the book on the right.
class _Header extends ConsumerWidget {
  final Book book;
  final double? progress;
  const _Header({required this.book, required this.progress});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final statuses = ref.watch(statusesProvider(book.serverUuid)).valueOrNull ?? const <StatusRef>[];

    Widget link(String text, String route) => InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => context.push(route),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600)),
          ),
        );

    final pct = progress == null ? null : progress!.clamp(0.0, 1.0).toDouble();

    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Covers(book: book),
      const SizedBox(width: 16),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (book.subtitle != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(book.subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          if (book.authors.isNotEmpty)
            Wrap(spacing: 6, children: [
              for (var i = 0; i < book.authors.length; i++)
                link(i < book.authors.length - 1 ? '${book.authors[i].name},' : book.authors[i].name, '/author/${book.authors[i].uuid}'),
            ]),
          if (book.narrators.isNotEmpty)
            Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Icon(Icons.mic_none_rounded, size: 16, color: scheme.onSurfaceVariant),
              Text('Narrated by', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              for (var i = 0; i < book.narrators.length; i++)
                link(i < book.narrators.length - 1 ? '${book.narrators[i].name},' : book.narrators[i].name, '/narrator/${book.narrators[i].uuid}'),
            ]),
          if (book.series.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              for (final s in book.series)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  avatar: const Icon(Icons.collections_bookmark_rounded, size: 16),
                  label: Text('${s.name}${s.position != null ? ' #${s.position!.toStringAsFixed(s.position! % 1 == 0 ? 0 : 1)}' : ''}'),
                  onPressed: () => context.push('/series/${s.uuid}'),
                ),
            ]),
          ],
          if (statuses.isNotEmpty) ...[
            const SizedBox(height: 6),
            _StatusPill(book: book, statuses: statuses),
          ],
          if (pct != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: pct, minHeight: 6),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text('${(pct * 100).round()}% complete', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ],
        ]),
      ),
    ]);
  }
}

/// Portrait text cover, with the square audiobook cover tucked over its corner
/// when the book has both, so the pair takes little more room than one cover.
class _Covers extends ConsumerWidget {
  final Book book;
  const _Covers({required this.book});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const w = 104.0;
    final text = book.hasEbook || book.hasReadaloud;
    final textFormat = book.hasEbook ? BookFormat.ebook : BookFormat.readaloud;
    if (!text) return _tappableCover(context, ref, book, BookFormat.audiobook, w);
    if (!book.hasAudiobook) return _tappableCover(context, ref, book, textFormat, w);

    const aw = 62.0, overlap = 24.0;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: w + overlap,
      height: w * 352 / 232 + 6,
      child: Stack(children: [
        Positioned(left: 0, top: 0, child: _tappableCover(context, ref, book, textFormat, w)),
        Positioned(
          right: 0,
          bottom: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: scheme.surface, width: 3),
              boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2))],
            ),
            child: _tappableCover(context, ref, book, BookFormat.audiobook, aw),
          ),
        ),
      ]),
    );
  }
}

class _StatusPill extends ConsumerWidget {
  final Book book;
  final List<StatusRef> statuses;
  const _StatusPill({required this.book, required this.statuses});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final current = statuses.where((s) => s.uuid == book.status?.uuid).firstOrNull;
    return PopupMenuButton<String>(
      tooltip: 'Change status',
      initialValue: current?.uuid,
      onSelected: (v) async {
        try {
          await ref.read(libraryProvider.notifier).setStatus(book, statuses.firstWhere((s) => s.uuid == v));
        } catch (e) {
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to update status: $e')));
        }
      },
      itemBuilder: (_) => [for (final s in statuses) PopupMenuItem(value: s.uuid, child: Text(s.name))],
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 5, 6, 5),
        decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(current?.name ?? 'Set status', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onSecondaryContainer)),
          Icon(Icons.arrow_drop_down_rounded, size: 20, color: scheme.onSecondaryContainer),
        ]),
      ),
    );
  }
}

// ----------------------------------------------------------------- summary
/// Four lines by default; tap to read the rest.
class _Summary extends StatefulWidget {
  final String text;
  const _Summary({required this.text});
  @override
  State<_Summary> createState() => _SummaryState();
}

class _SummaryState extends State<_Summary> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final long = widget.text.length > 220;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Summary', style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: Text(
          widget.text,
          maxLines: _open || !long ? null : 4,
          overflow: _open || !long ? TextOverflow.clip : TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium,
        ),
      ),
      if (long)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 4)),
            onPressed: () => setState(() => _open = !_open),
            child: Text(_open ? 'Show less' : 'Read more'),
          ),
        ),
    ]);
  }
}

// ------------------------------------------------------------ format cards
/// One slim row per format: icon, name + state, and the actions that make
/// sense right now (download / pause / resume / cancel / open / remove).
class _FormatCard extends ConsumerWidget {
  final Book book;
  final BookFormat format;
  final DownloadInfo info;
  const _FormatCard({required this.book, required this.format, required this.info});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dls = ref.read(downloadsProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final icon = switch (format) {
      BookFormat.readaloud => Icons.record_voice_over_rounded,
      BookFormat.ebook => Icons.menu_book_rounded,
      BookFormat.audiobook => Icons.headphones_rounded,
    };

    // info.progress runs 0..0.9 for the transfer; show it as 0..100%.
    final pct = (info.progress / 0.9).clamp(0.0, 1.0).toDouble();
    final pctText = '${(pct * 100).round()}%';
    final subtitle = info.done
        ? 'On this device'
        : info.downloading
            ? (info.progress == 0
                ? (info.received > 0 ? 'Downloading \u00b7 ${(info.received / 1048576).toStringAsFixed(1)} MB' : 'Starting\u2026')
                : 'Downloading \u00b7 $pctText')
            : info.extracting
                ? 'Unpacking\u2026'
                : info.paused
                    ? 'Paused \u00b7 $pctText'
                    : info.failed
                        ? (info.resumable ? 'Interrupted \u00b7 $pctText' : 'Download failed')
                        : 'Not downloaded';

    ButtonStyle? small(Color? fg) => IconButton.styleFrom(
          visualDensity: VisualDensity.compact,
          foregroundColor: fg,
        );

    final List<Widget> actions;
    if (info.downloading) {
      actions = [
        IconButton(style: small(null), icon: const Icon(Icons.pause_rounded), tooltip: 'Pause', onPressed: () => dls.pause(book, format)),
        IconButton(style: small(null), icon: const Icon(Icons.close_rounded), tooltip: 'Cancel', onPressed: () => dls.cancel(book, format)),
      ];
    } else if (info.extracting) {
      actions = const [
        Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))),
      ];
    } else if (info.resumable) {
      actions = [
        IconButton.filledTonal(
          style: small(null),
          icon: const Icon(Icons.play_arrow_rounded),
          tooltip: 'Resume',
          onPressed: () => dls.resume(book, format),
        ),
        IconButton(style: small(null), icon: const Icon(Icons.close_rounded), tooltip: 'Discard download', onPressed: () => dls.cancel(book, format)),
      ];
    } else if (info.done) {
      actions = [
        FilledButton.tonal(
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          onPressed: () => context.push(routeFor(book, format)),
          child: Text(format == BookFormat.audiobook ? 'Listen' : 'Read'),
        ),
        IconButton(
          style: small(null),
          icon: const Icon(Icons.delete_outline_rounded),
          tooltip: 'Remove from device',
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
      ];
    } else {
      actions = [
        IconButton.filledTonal(
          style: small(null),
          icon: Icon(info.failed ? Icons.refresh_rounded : Icons.download_rounded),
          tooltip: info.failed ? 'Retry' : 'Download',
          onPressed: () => dls.start(book, format),
        ),
      ];
    }

    final showBar = info.active || info.paused || (info.failed && info.resumable);
    return Card.filled(
      margin: const EdgeInsets.symmetric(vertical: 3),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          child: Row(children: [
            Icon(icon, size: 22, color: scheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(format.label, style: theme.textTheme.titleSmall),
                  Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: info.failed ? scheme.error : scheme.onSurfaceVariant)),
                ]),
              ),
            ),
            ...actions,
          ]),
        ),
        if (showBar) LinearProgressIndicator(value: info.extracting || (info.downloading && info.progress == 0) ? null : pct, minHeight: 3),
        if (info.failed && info.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Align(alignment: Alignment.centerLeft, child: Text('Download failed: ${info.error}', style: theme.textTheme.bodySmall?.copyWith(color: scheme.error))),
          ),
      ]),
    );
  }
}

/// A cover that opens its format: audiobook cover -> player, ebook cover ->
/// reader. If that format is not downloaded yet it starts (or resumes) the
/// download.
Widget _tappableCover(BuildContext context, WidgetRef ref, Book book, BookFormat format, double width) {
  return GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () {
      final info = ref.read(downloadsProvider)['${book.uuid}|${format.apiName}'];
      if (info != null && info.done) {
        context.push(routeFor(book, format));
      } else {
        if (info == null || !info.active) ref.read(downloadsProvider.notifier).start(book, format);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Downloading the ${format.label.toLowerCase()} first\u2026')));
      }
    },
    child: BookCover(book: book, audio: format == BookFormat.audiobook, width: width),
  );
}
