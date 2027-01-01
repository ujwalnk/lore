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
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
        // The choice: ebook / audiobook covers side by side, each one tappable.
        _FormatPicker(book: book, downloads: dl),
        const SizedBox(height: 20),
        _Info(book: book, progress: lib.positions[uuid]?.locator.totalProgression),
        if (summary != null && summary.isNotEmpty) ...[
          const SizedBox(height: 20),
          _Summary(text: summary),
        ],
        if (book.tags.isNotEmpty) ...[
          const SizedBox(height: 12),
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

// -------------------------------------------------------------------- info
/// Subtitle, people, series, status and progress, under the covers.
class _Info extends ConsumerWidget {
  final Book book;
  final double? progress;
  const _Info({required this.book, required this.progress});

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

    final pct = progress?.clamp(0.0, 1.0).toDouble();

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (book.subtitle != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(book.subtitle!, style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant)),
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
      if (book.series.isNotEmpty || statuses.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final s in book.series)
            ActionChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: const Icon(Icons.collections_bookmark_rounded, size: 16),
              label: Text('${s.name}${s.position != null ? ' #${s.position!.toStringAsFixed(s.position! % 1 == 0 ? 0 : 1)}' : ''}'),
              onPressed: () => context.push('/series/${s.uuid}'),
            ),
          if (statuses.isNotEmpty) _StatusPill(book: book, statuses: statuses),
        ]),
      ],
      if (pct != null) ...[
        const SizedBox(height: 14),
        ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: pct, minHeight: 6)),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('${(pct * 100).round()}% complete', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ),
      ],
    ]);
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

// ----------------------------------------------------------- format picker
String _stateText(DownloadInfo info) {
  // info.progress runs 0..0.9 for the transfer; show it as 0..100%.
  final pctText = '${((info.progress / 0.9).clamp(0.0, 1.0) * 100).round()}%';
  if (info.done) return 'On this device';
  if (info.downloading) {
    if (info.progress == 0) {
      return info.received > 0 ? '${(info.received / 1048576).toStringAsFixed(1)} MB' : 'Starting\u2026';
    }
    return 'Downloading \u00b7 $pctText';
  }
  if (info.extracting) return 'Unpacking\u2026';
  if (info.paused) return 'Paused \u00b7 $pctText';
  if (info.failed) return info.resumable ? 'Interrupted \u00b7 $pctText' : 'Download failed';
  return 'Not downloaded';
}

IconData _iconFor(BookFormat f) => switch (f) {
      BookFormat.readaloud => Icons.record_voice_over_rounded,
      BookFormat.ebook => Icons.menu_book_rounded,
      BookFormat.audiobook => Icons.headphones_rounded,
    };

String _openLabel(BookFormat f) => f == BookFormat.audiobook ? 'Listen' : 'Read';

/// Opens [format] when it is on the device, otherwise starts (or resumes) its
/// download.
void _openOrDownload(BuildContext context, WidgetRef ref, Book book, BookFormat format) {
  final info = ref.read(downloadsProvider)['${book.uuid}|${format.apiName}'];
  if (info != null && info.done) {
    context.push(routeFor(book, format));
    return;
  }
  if (info == null || !info.active) ref.read(downloadsProvider.notifier).start(book, format);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Downloading the ${format.label.toLowerCase()} first\u2026')));
}

Future<void> _confirmRemove(BuildContext context, WidgetRef ref, Book book, BookFormat format) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Remove download?'),
      content: Text('Remove the ${format.label.toLowerCase()} from this device?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
      ],
    ),
  );
  if (ok == true) await ref.read(downloadsProvider.notifier).remove(book, format);
}

/// The one decision on this screen: the text cover (ebook, or readaloud when
/// that is all there is) and the audiobook cover side by side, both the same
/// height and both big enough to hit without aiming. Readaloud, when it comes
/// as well as an ebook, gets a single row of its own underneath.
class _FormatPicker extends StatelessWidget {
  final Book book;
  final Map<String, DownloadInfo> downloads;
  const _FormatPicker({required this.book, required this.downloads});

  DownloadInfo _info(BookFormat f) => downloads['${book.uuid}|${f.apiName}'] ?? const DownloadInfo('NONE');

  @override
  Widget build(BuildContext context) {
    final hasText = book.hasEbook || book.hasReadaloud;
    final textFormat = book.hasEbook ? BookFormat.ebook : BookFormat.readaloud;
    final both = hasText && book.hasAudiobook;
    final scheme = Theme.of(context).colorScheme;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, c) {
        const gap = 16.0, textRatio = 232 / 352;
        // Cover sizes (width, height). With both, they share one height and
        // together span the full width; a lone cover is shown larger.
        final double textW, textH, audioS;
        if (both) {
          final h = ((c.maxWidth - gap) / (textRatio + 1)).clamp(0.0, 240.0).toDouble();
          textH = h;
          textW = h * textRatio;
          audioS = h;
        } else {
          textW = (c.maxWidth * 0.5).clamp(0.0, 200.0).toDouble();
          textH = textW / textRatio;
          audioS = (c.maxWidth * 0.64).clamp(0.0, 240.0).toDouble();
        }
        final tiles = <Widget>[
          if (hasText) _FormatTile(book: book, format: textFormat, info: _info(textFormat), coverWidth: textW, height: textH),
          if (book.hasAudiobook) _FormatTile(book: book, format: BookFormat.audiobook, info: _info(BookFormat.audiobook), coverWidth: audioS, height: audioS),
        ];
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              tiles[i],
            ],
          ],
        );
      }),
      if (book.hasEbook && book.hasReadaloud) ...[
        const SizedBox(height: 16),
        _ReadaloudRow(book: book, info: _info(BookFormat.readaloud)),
      ],
      if (book.readaloudStatus != null && !book.hasReadaloud)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.info_outline_rounded, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Flexible(
              child: Text('Readaloud is ${book.readaloudStatus!.toLowerCase()} on the server.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ]),
        ),
    ]);
  }
}

/// A cover with its name, state and a single clear action beneath it.
class _FormatTile extends ConsumerWidget {
  final Book book;
  final BookFormat format;
  final DownloadInfo info;
  final double coverWidth;
  final double height;
  const _FormatTile({required this.book, required this.format, required this.info, required this.coverWidth, required this.height});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dls = ref.read(downloadsProvider.notifier);
    final pct = (info.progress / 0.9).clamp(0.0, 1.0).toDouble();
    final audio = format == BookFormat.audiobook;

    // Small state badge on the cover's corner.
    final Widget badge;
    if (info.done) {
      badge = Icon(Icons.check_circle_rounded, size: 22, color: scheme.primary);
    } else if (info.active) {
      badge = SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 3, value: info.extracting || info.progress == 0 ? null : pct),
      );
    } else {
      badge = Icon(info.failed ? Icons.error_rounded : Icons.download_for_offline_rounded, size: 22, color: info.failed ? scheme.error : scheme.onSurfaceVariant);
    }

    final ButtonStyle btn = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(44),
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );

    final Widget action;
    if (info.downloading) {
      action = Row(children: [
        Expanded(child: Tooltip(message: 'Pause', child: FilledButton.tonal(style: btn, onPressed: () => dls.pause(book, format), child: const Icon(Icons.pause_rounded)))),
        const SizedBox(width: 8),
        Expanded(child: Tooltip(message: 'Cancel', child: OutlinedButton(style: btn, onPressed: () => dls.cancel(book, format), child: const Icon(Icons.close_rounded)))),
      ]);
    } else if (info.extracting) {
      action = const SizedBox(height: 44);
    } else if (info.resumable) {
      action = Row(children: [
        Expanded(child: Tooltip(message: 'Resume', child: FilledButton.tonal(style: btn, onPressed: () => dls.resume(book, format), child: const Icon(Icons.play_arrow_rounded)))),
        const SizedBox(width: 8),
        Expanded(child: Tooltip(message: 'Discard download', child: OutlinedButton(style: btn, onPressed: () => dls.cancel(book, format), child: const Icon(Icons.close_rounded)))),
      ]);
    } else if (info.done) {
      action = FilledButton(
        style: btn,
        onPressed: () => context.push(routeFor(book, format)),
        child: Text(_openLabel(format)),
      );
    } else {
      action = FilledButton.tonal(
        style: btn,
        onPressed: () => dls.start(book, format),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(info.failed ? 'Retry' : 'Download')),
      );
    }

    return SizedBox(
      width: coverWidth,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The cover itself is the big tap target.
        SizedBox(
          height: height,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Material(
              elevation: 3,
              shadowColor: Colors.black54,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: Stack(children: [
                BookCover(book: book, audio: audio, width: coverWidth, radius: BorderRadius.zero),
                Positioned.fill(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(onTap: () => _openOrDownload(context, ref, book, format)),
                  ),
                ),
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(color: scheme.surface.withValues(alpha: .92), shape: BoxShape.circle),
                      child: badge,
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 10),
        // Rows that only some states fill keep their height in every state, so
        // the buttons of the two tiles stay level.
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(children: [
            Icon(_iconFor(format), size: 18, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(child: Text(format.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall)),
            if (info.done)
              SizedBox(
                width: 28,
                height: 28,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  icon: const Icon(Icons.delete_outline_rounded),
                  tooltip: 'Remove from device',
                  onPressed: () => _confirmRemove(context, ref, book, format),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 4),
          child: Text(
            _stateText(info),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: info.failed ? scheme.error : scheme.onSurfaceVariant),
          ),
        ),
        SizedBox(
          height: 10,
          child: info.active || info.paused || (info.failed && info.resumable)
              ? Align(
                  alignment: Alignment.topCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: info.extracting || (info.downloading && info.progress == 0) ? null : pct, minHeight: 4),
                  ),
                )
              : null,
        ),
        action,
        if (info.failed && info.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Failed: ${info.error}', maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
          ),
      ]),
    );
  }
}

/// Readaloud next to an ebook: one tonal row, same actions as a cover tile.
class _ReadaloudRow extends ConsumerWidget {
  final Book book;
  final DownloadInfo info;
  const _ReadaloudRow({required this.book, required this.info});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const format = BookFormat.readaloud;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dls = ref.read(downloadsProvider.notifier);
    final pct = (info.progress / 0.9).clamp(0.0, 1.0).toDouble();

    final List<Widget> actions;
    if (info.downloading) {
      actions = [
        IconButton(icon: const Icon(Icons.pause_rounded), tooltip: 'Pause', onPressed: () => dls.pause(book, format)),
        IconButton(icon: const Icon(Icons.close_rounded), tooltip: 'Cancel', onPressed: () => dls.cancel(book, format)),
      ];
    } else if (info.extracting) {
      actions = const [Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)))];
    } else if (info.resumable) {
      actions = [
        IconButton.filledTonal(icon: const Icon(Icons.play_arrow_rounded), tooltip: 'Resume', onPressed: () => dls.resume(book, format)),
        IconButton(icon: const Icon(Icons.close_rounded), tooltip: 'Discard download', onPressed: () => dls.cancel(book, format)),
      ];
    } else if (info.done) {
      actions = [
        IconButton(
          icon: const Icon(Icons.delete_outline_rounded),
          tooltip: 'Remove from device',
          onPressed: () => _confirmRemove(context, ref, book, format),
        ),
        FilledButton(onPressed: () => context.push(routeFor(book, format)), child: const Text('Read')),
      ];
    } else {
      actions = [
        FilledButton.tonal(onPressed: () => dls.start(book, format), child: Text(info.failed ? 'Retry' : 'Download')),
      ];
    }

    return Card.filled(
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
          child: Row(children: [
            Icon(_iconFor(format), color: scheme.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(format.label, style: theme.textTheme.titleSmall),
                Text(
                  info.done || info.active || info.paused || info.failed ? _stateText(info) : 'Text and audio in sync',
                  style: theme.textTheme.bodySmall?.copyWith(color: info.failed ? scheme.error : scheme.onSurfaceVariant),
                ),
              ]),
            ),
            ...actions,
          ]),
        ),
        if (info.active || info.paused || (info.failed && info.resumable))
          LinearProgressIndicator(value: info.extracting || (info.downloading && info.progress == 0) ? null : pct, minHeight: 3),
      ]),
    );
  }
}
